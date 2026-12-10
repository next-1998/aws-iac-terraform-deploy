############################################################
# Karpenter (06-eks-pod node_autoscaler = "karpenter", svc 노드만)
#   mgmt 노드는 05-eks-node managed 노드그룹 그대로. Karpenter 컨트롤러는 mgmt 노드에서 돌고 svc 노드를 띄움
#   Terraform이 미리 만드는 것 (IAM은 VPC endpoint가 없어 컨트롤러가 만들지 않게 함)
#     노드 역할 <np>-role-kpnode-01 + 인스턴스 프로필 <np>-ipf-kpnode-01 + access entry (EC2_LINUX)
#     중단 알림 SQS <np>-sqs-karpenter-01 + EventBridge 규칙 5개 (<np>-evb-rule-kp<종류>-01)
#   설치: helm karpenter (CRD 포함) → helm karpenter-nodes (이 폴더 charts/, EC2NodeClass·NodePool)
#     노드 정의를 kubernetes_manifest로 만들지 않는 이유: CRD가 plan 때 없으면 kubernetes_manifest plan이 실패함
############################################################

locals {
  kp_on   = var.karpenter != null
  kp_sa   = "karpenter"
  kp_name = "svc" # EC2NodeClass·NodePool 이름

  # 중단·상태 이벤트 (공식 v1.15.4 cloudformation.yaml 과 같은 5종)
  kp_events = {
    health    = { source = "aws.health", detail_type = "AWS Health Event" }
    spot      = { source = "aws.ec2", detail_type = "EC2 Spot Instance Interruption Warning" }
    rebalance = { source = "aws.ec2", detail_type = "EC2 Instance Rebalance Recommendation" }
    state     = { source = "aws.ec2", detail_type = "EC2 Instance State-change Notification" }
    capres    = { source = "aws.ec2", detail_type = "EC2 Capacity Reservation Instance Interruption Warning" }
  }
}

data "aws_partition" "current" {}

# ── 노드 역할·인스턴스 프로필·access entry ─────────────────
module "kp_node_role" {
  source = "../../../aws-iac-terraform-module/module/security/aws-iam-workload/role"
  count  = local.kp_on ? 1 : 0

  name               = "${var.np}-role-kpnode-01"
  description        = "Karpenter node role for ${var.cluster.name}"
  assume_role_policy = templatefile("${path.module}/../eks-nodegroup/policies/ec2-trust.json.tftpl", {})

  common_tags = var.common_tags
  site        = var.site
  stack       = "eks-platform"
  key_target  = "kpnode"
}

# 05-eks-node 노드그룹 역할과 같은 정책 (VPC CNI 권한은 Pod Identity cni 역할이 가짐)
module "kp_node_role_policy" {
  source = "../../../aws-iac-terraform-module/module/security/aws-iam-workload/role-policy-attachment"
  count  = local.kp_on ? 1 : 0

  role_name = module.kp_node_role[0].name
  policy_arns = {
    worker           = "arn:${data.aws_partition.current.partition}:iam::aws:policy/AmazonEKSWorkerNodePolicy"
    ecr              = "arn:${data.aws_partition.current.partition}:iam::aws:policy/AmazonEC2ContainerRegistryPullOnly"
    ssm              = "arn:${data.aws_partition.current.partition}:iam::aws:policy/AmazonSSMManagedInstanceCore"
    cloudwatch_agent = "arn:${data.aws_partition.current.partition}:iam::aws:policy/CloudWatchAgentServerPolicy"
  }
}

module "kp_node_role_logs_guard" {
  source = "../../../aws-iac-terraform-module/module/security/aws-iam-workload/role-policy"
  count  = local.kp_on ? 1 : 0

  role_name = module.kp_node_role[0].name
  policies = {
    "${var.np}-kpnode-logs-guard" = templatefile("${path.module}/../eks-nodegroup/policies/logs-guard.json.tftpl", {})
  }
}

module "kp_instance_profile" {
  source = "../../../aws-iac-terraform-module/module/security/aws-iam-workload/instance-profile"
  count  = local.kp_on ? 1 : 0

  name      = "${var.np}-ipf-kpnode-01"
  role_name = module.kp_node_role[0].name

  common_tags = var.common_tags
  site        = var.site
  stack       = "eks-platform"
  key_target  = "kpnode"
}

# managed 노드그룹은 EKS가 access entry를 자동으로 만들지만 Karpenter 노드는 직접 등록
module "kp_access_entry" {
  source = "../../../aws-iac-terraform-module/module/container/aws-eks-workload/access-entry"
  count  = local.kp_on ? 1 : 0

  cluster_name  = var.cluster.name
  principal_arn = module.kp_node_role[0].arn
  type          = "EC2_LINUX"

  common_tags = var.common_tags
  site        = var.site
  stack       = "eks-platform"
  key_target  = "kpnode"
}

# ── 중단 알림 SQS + EventBridge ────────────────────────────
module "kp_queue" {
  source = "../../../aws-iac-terraform-module/module/monitor_log/aws-sqs-workload/queue"
  count  = local.kp_on ? 1 : 0

  name                      = "${var.np}-sqs-karpenter-01"
  message_retention_seconds = 300 # 공식 값 (오래된 알림은 의미 없음)
  # 암호화: SQS 관리형(SSE-SQS). EventBridge가 KMS 키 큐에 보내려면 키 정책에 events 서비스가 필요해 공식 구성과 같게 둠

  common_tags = var.common_tags
  site        = var.site
  stack       = "eks-platform"
  key_target  = "karpenter"
}

module "kp_queue_policy" {
  source = "../../../aws-iac-terraform-module/module/monitor_log/aws-sqs-workload/queue-policy"
  count  = local.kp_on ? 1 : 0

  queue_url = module.kp_queue[0].url
  policy = jsonencode({
    Version = "2012-10-17"
    Id      = "EC2InterruptionPolicy"
    Statement = [
      {
        Effect    = "Allow"
        Principal = { Service = ["events.amazonaws.com", "sqs.amazonaws.com"] }
        Action    = "sqs:SendMessage"
        Resource  = module.kp_queue[0].arn
      },
      {
        Sid       = "DenyHTTP"
        Effect    = "Deny"
        Principal = "*"
        Action    = "sqs:*"
        Resource  = module.kp_queue[0].arn
        Condition = { Bool = { "aws:SecureTransport" = "false" } }
      },
    ]
  })
}

module "kp_event_rule" {
  source   = "../../../aws-iac-terraform-module/module/monitor_log/aws-cloudwatch-workload/event-rule"
  for_each = local.kp_on ? local.kp_events : {}

  name          = "${var.np}-evb-rule-kp${each.key}-01"
  description   = "Karpenter interruption: ${each.value.detail_type}"
  event_pattern = jsonencode({ source = [each.value.source], "detail-type" = [each.value.detail_type] })

  common_tags = var.common_tags
  site        = var.site
  stack       = "eks-platform"
  key_target  = "kp${each.key}"
}

module "kp_event_target" {
  source   = "../../../aws-iac-terraform-module/module/monitor_log/aws-cloudwatch-workload/event-target"
  for_each = module.kp_event_rule

  rule       = each.value.name
  target_id  = "KarpenterInterruptionQueueTarget"
  arn        = module.kp_queue[0].arn
  pass_event = true # 이벤트 원문 그대로 (Karpenter가 해석)
}

# ── 컨트롤러 (Pod Identity + Helm) ─────────────────────────
module "kp_pod_identity" {
  source = "../../../aws-iac-terraform-module/module/container/aws-eks-workload/pod-identity-association"
  count  = local.kp_on ? 1 : 0

  cluster_name    = var.cluster.name
  namespace       = "kube-system"
  service_account = local.kp_sa
  role_arn        = local.role_arns["karpenter"]

  common_tags = var.common_tags
  site        = var.site
  stack       = "eks-platform"
  key_target  = "karpenter"
}

locals {
  kp_values = local.kp_on ? {
    settings = {
      clusterName       = var.cluster.name
      clusterEndpoint   = var.cluster.endpoint       # DescribeCluster 없이 주소를 앎
      isolatedVPC       = var.karpenter.isolated_vpc # 폐쇄망: 가격 API(인터넷 전용) 안 부름
      interruptionQueue = module.kp_queue[0].name
    }
    controller = {
      image = {
        repository = var.karpenter.image
        tag        = var.karpenter.image_tag
        digest     = "" # 차트 기본 digest(공식 이미지)는 반입한 이미지와 다를 수 있어 비움
      }
    }
    replicas = var.karpenter.replicas
    serviceAccount = {
      create = true
      name   = local.kp_sa # Pod Identity 연결과 같은 이름
    }
    nodeSelector      = var.placement.node_selector
    tolerations       = var.placement.tolerations
    priorityClassName = coalesce(var.platform_priority_class, "system-cluster-critical")
  } : null

  kp_node_class = local.kp_on ? merge(
    {
      instanceProfile            = module.kp_instance_profile[0].name # 미리 만든 프로필 (컨트롤러는 IAM을 만들지 않음)
      amiSelectorTerms           = var.karpenter.ami.id != null ? [{ id = var.karpenter.ami.id }] : [{ alias = var.karpenter.ami.alias }]
      subnetSelectorTerms        = [for s in var.karpenter.subnet_ids : { id = s }]
      securityGroupSelectorTerms = [for s in var.karpenter.security_group_ids : { id = s }]
      metadataOptions = {
        httpEndpoint            = "enabled"
        httpProtocolIPv6        = "disabled"
        httpPutResponseHopLimit = var.karpenter.metadata_hop_limit
        httpTokens              = "required"
      }
      blockDeviceMappings = [{
        deviceName = "/dev/xvda"
        ebs = {
          volumeSize          = "${var.karpenter.disk_size}Gi"
          volumeType          = "gp3"
          encrypted           = true
          kmsKeyID            = var.karpenter.kms_key_arn
          deleteOnTermination = true
        }
      }]
      tags = var.karpenter.node_tags
    },
    # custom AMI(id)면 사용자 데이터 형식을 알려야 함 (alias면 alias가 정함)
    var.karpenter.ami.id != null ? { amiFamily = "AL2023" } : {},
  ) : null

  kp_node_pool = local.kp_on ? {
    template = {
      metadata = { labels = var.karpenter.labels }
      spec = merge(
        {
          nodeClassRef = { group = "karpenter.k8s.aws", kind = "EC2NodeClass", name = local.kp_name }
          requirements = [for r in var.karpenter.requirements : { for k, v in r : k => v if v != null }] # Exists·DoesNotExist는 values 없음
          expireAfter  = var.karpenter.expire_after
        },
        length(var.karpenter.taints) > 0 ? { taints = [for t in var.karpenter.taints : { for k, v in t : k => v if v != null }] } : {},
      )
    }
    limits = { cpu = tostring(var.karpenter.limits.cpu), memory = var.karpenter.limits.memory }
    disruption = {
      consolidationPolicy = var.karpenter.consolidation_policy
      consolidateAfter    = var.karpenter.consolidate_after
    }
  } : null
}

resource "helm_release" "karpenter" {
  count = local.kp_on ? 1 : 0

  name                = "karpenter"
  namespace           = "kube-system"
  repository          = var.karpenter.chart.repository
  chart               = var.karpenter.chart.name
  version             = var.karpenter.chart.version
  repository_username = var.karpenter.chart.repository == null ? null : try(var.chart_auth.username, null)
  repository_password = var.karpenter.chart.repository == null ? null : try(var.chart_auth.password, null)
  wait                = true
  timeout             = 600

  values = [yamlencode(local.kp_values)]

  # 권한·큐·노드 등록이 먼저 있어야 컨트롤러가 정상 시작
  depends_on = [module.kp_pod_identity, module.kp_queue_policy, module.kp_access_entry]
}

# 노드 정의 (EC2NodeClass·NodePool): 이 폴더 charts/karpenter-nodes, 값은 Terraform이 만듦
resource "helm_release" "karpenter_nodes" {
  count = local.kp_on ? 1 : 0

  name      = "karpenter-nodes"
  namespace = "kube-system"
  chart     = "${path.module}/charts/karpenter-nodes"
  wait      = true
  timeout   = 600

  values = [yamlencode({
    name      = local.kp_name
    nodeClass = local.kp_node_class
    nodePool  = local.kp_node_pool
  })]

  # CRD는 karpenter 차트가 설치. 지울 때는 이것이 먼저 지워짐 (컨트롤러가 살아 있을 때 노드 정리)
  depends_on = [helm_release.karpenter, module.kp_node_role_policy, module.kp_node_role_logs_guard]
}
