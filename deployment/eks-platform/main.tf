############################################################
# eks-platform (06-eks-pod 기반): StorageClass, PriorityClass, namespace Pod Security 라벨,
#   AWS Load Balancer Controller (Pod Identity 역할 + Helm) + IngressClass, Cluster Autoscaler, Karpenter (karpenter.tf)
#   kubernetes/helm provider는 단계 루트가 넘김 (04-eks 주소·CA + aws eks get-token)
############################################################

# ── Pod Identity 역할 (LB Controller 등) ───────────────────
module "pod_roles" {
  source = "../eks-pod-roles"
  count  = length(var.pod_roles) > 0 ? 1 : 0

  name         = "eks-platform"
  np           = var.np
  site         = var.site
  cluster_name = var.cluster.name
  pod_roles    = var.pod_roles
  karpenter = {
    node_role_arn = try(module.kp_node_role[0].arn, null)
    queue_arn     = try(module.kp_queue[0].arn, null)
  }
  keda_scalers = try(var.keda.aws_scalers, [])
  common_tags  = var.common_tags
}

locals {
  role_arns = try(module.pod_roles[0].role_arns, {})
}

# ── StorageClass ───────────────────────────────────────────
resource "kubernetes_storage_class_v1" "gp3" {
  count = var.storage.gp3 == null ? 0 : 1

  metadata {
    name = var.storage.gp3.name
    annotations = var.storage.gp3.default ? {
      "storageclass.kubernetes.io/is-default-class" = "true"
    } : {}
  }

  storage_provisioner    = "ebs.csi.aws.com"
  reclaim_policy         = "Delete"
  volume_binding_mode    = "WaitForFirstConsumer"
  allow_volume_expansion = true

  parameters = merge(
    { type = "gp3", encrypted = "true", kmsKeyId = var.storage.gp3.kms_key_arn },
    var.storage.gp3.iops == null ? {} : { iops = tostring(var.storage.gp3.iops) },
    var.storage.gp3.throughput == null ? {} : { throughput = tostring(var.storage.gp3.throughput) },
  )
}

resource "kubernetes_storage_class_v1" "efs" {
  count = var.storage.efs == null ? 0 : 1

  metadata {
    name = var.storage.efs.name
  }

  storage_provisioner = "efs.csi.aws.com"
  reclaim_policy      = "Delete"
  volume_binding_mode = "Immediate"

  parameters = {
    provisioningMode = "efs-ap" # 액세스 포인트를 PV마다 만듦 (동적 프로비저닝)
    fileSystemId     = var.storage.efs.file_system_id
    directoryPerms   = var.storage.efs.directory_perms
  }
}

# ── PriorityClass ──────────────────────────────────────────
resource "kubernetes_priority_class_v1" "this" {
  for_each = var.priority_classes

  metadata {
    name = each.key
  }
  value          = each.value
  global_default = false
  description    = "IaC ${each.key} (06-eks-pod)"
}

# ── namespace Pod Security 라벨 (있는 namespace에 라벨만) ──
resource "kubernetes_labels" "pod_security" {
  for_each = var.pod_security == null ? toset([]) : toset(var.pod_security.namespaces)

  api_version = "v1"
  kind        = "Namespace"
  metadata {
    name = each.key
  }
  labels = {
    "pod-security.kubernetes.io/enforce" = var.pod_security.enforce
    "pod-security.kubernetes.io/warn"    = var.pod_security.warn
    "pod-security.kubernetes.io/audit"   = var.pod_security.warn
  }
}

# ── AWS Load Balancer Controller (필수) ────────────────────
#   06을 켜면 항상 설치 (2026-12-14 사용자 결정). 다른 Helm 릴리스(CA, Karpenter, Istio, Kyverno, KEDA)는
#   depends_on = [helm_release.lbc]로 이것 다음에 설치: LB Controller webhook(mservice, failurePolicy Fail)이
#   모든 Service 생성에 걸려, 준비 전에 Service를 만들면 "no endpoints available for service
#   aws-load-balancer-webhook-service"로 실패 (2026-12-14 실계정, 한 번에 설치할 때). 지울 때는 반대로 이것이 마지막
locals {
  lbc_sa = "aws-load-balancer-controller"
}

module "lbc_pod_identity" {
  source = "../../../aws-iac-terraform-module/module/container/aws-eks-workload/pod-identity-association"

  cluster_name    = var.cluster.name
  namespace       = "kube-system"
  service_account = local.lbc_sa
  role_arn        = local.role_arns["lbc"]

  common_tags = var.common_tags
  site        = var.site
  stack       = "eks-platform"
  key_target  = "lbc"
}

resource "helm_release" "lbc" {
  name       = "aws-load-balancer-controller"
  namespace  = "kube-system"
  repository = var.lb_controller.chart.repository
  chart      = var.lb_controller.chart.name
  version    = var.lb_controller.chart.version
  wait       = true
  atomic     = true # 실패하면 되돌림 (설치 실패 릴리스가 남아 다음 apply가 "cannot re-use a name"으로 막히지 않게)
  timeout    = 600

  values = [yamlencode({
    clusterName  = var.cluster.name
    region       = var.cluster.region
    vpcId        = var.cluster.vpc_id # IMDS 없이 VPC를 앎
    replicaCount = var.lb_controller.replicas
    # 업그레이드 때 webhook 인증서를 새로 만들지 않음 (차트 기본 false: 새 인증서가 Pod에 반영되기 전
    # Service 등 생성이 webhook x509 오류로 실패, 2026-12-14 실계정 확인)
    keepTLSSecret = true
    image = {
      repository = var.lb_controller.image
      tag        = var.lb_controller.image_tag
    }
    serviceAccount = {
      create = true
      name   = local.lbc_sa # Pod Identity 연결과 같은 이름
    }
    nodeSelector      = var.placement.node_selector
    tolerations       = var.placement.tolerations
    priorityClassName = coalesce(var.platform_priority_class, "system-cluster-critical")
    # 폐쇄망: Shield·WAF API endpoint가 없어 끔 (켜면 그 API를 부름)
    enableShield = false
    enableWaf    = false
    enableWafv2  = false
    # IngressClass (이름 alb 기본)
    createIngressClassResource = true
    ingressClass               = var.lb_controller.ingress_class
    ingressClassConfig = {
      default = var.lb_controller.default_ingress_class
    }
    defaultTargetType = "ip" # 대상 = Pod IP
  })]

  # Pod가 뜨기 전에 권한(Pod Identity)이 있어야 함
  depends_on = [module.lbc_pod_identity]
}

# 선택형(count)이던 때의 state 주소 → 필수 (2026-12-14 사용자 결정)
moved {
  from = module.lbc_pod_identity[0]
  to   = module.lbc_pod_identity
}
moved {
  from = helm_release.lbc[0]
  to   = helm_release.lbc
}

# ── Cluster Autoscaler ─────────────────────────────────────
#   EKS managed 노드그룹 ASG의 태그(k8s.io/cluster-autoscaler/<클러스터> = owned, enabled)로 대상을 찾음
#   노드 수(desired)는 05-eks-node가 되돌리지 않음 (node-group 모듈 ignore_changes)
locals {
  ca_sa = "cluster-autoscaler"
}

module "ca_pod_identity" {
  source = "../../../aws-iac-terraform-module/module/container/aws-eks-workload/pod-identity-association"
  count  = var.cluster_autoscaler == null ? 0 : 1

  cluster_name    = var.cluster.name
  namespace       = "kube-system"
  service_account = local.ca_sa
  role_arn        = local.role_arns["ca"]

  common_tags = var.common_tags
  site        = var.site
  stack       = "eks-platform"
  key_target  = "ca"
}

resource "helm_release" "ca" {
  count = var.cluster_autoscaler == null ? 0 : 1

  name       = "cluster-autoscaler"
  namespace  = "kube-system"
  repository = var.cluster_autoscaler.chart.repository
  chart      = var.cluster_autoscaler.chart.name
  version    = var.cluster_autoscaler.chart.version
  wait       = true
  atomic     = true # 실패하면 되돌림 (설치 실패 릴리스가 남아 다음 apply가 "cannot re-use a name"으로 막히지 않게)
  timeout    = 600

  values = [yamlencode({
    cloudProvider    = "aws"
    awsRegion        = var.cluster.region
    autoDiscovery    = { clusterName = var.cluster.name }
    fullnameOverride = "cluster-autoscaler"
    replicaCount     = var.cluster_autoscaler.replicas
    image = {
      repository = var.cluster_autoscaler.image
      tag        = var.cluster_autoscaler.image_tag
    }
    rbac = {
      serviceAccount = {
        create = true
        name   = local.ca_sa # Pod Identity 연결과 같은 이름
      }
    }
    nodeSelector      = var.placement.node_selector
    tolerations       = var.placement.tolerations
    priorityClassName = coalesce(var.platform_priority_class, "system-cluster-critical")
    extraArgs = {
      expander                      = "least-waste"
      balance-similar-node-groups   = true # 같은 노드그룹을 AZ마다 나눈 경우 고르게
      skip-nodes-with-local-storage = false
    }
  })]

  depends_on = [module.ca_pod_identity, helm_release.lbc] # 권한 다음, LB Controller 다음 (main.tf LB Controller 설명)
}
