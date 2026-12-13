############################################################
# Pod Identity 역할 <np>-role-pod<키>-01 (addon·앱 Pod 권한)
#   노드 IMDS를 쓰지 않고 Pod마다 필요한 권한만 줌. 연결(서비스 계정 ↔ 역할)은 addon 모듈의 pod_identity_associations
#   04-eks(클러스터: vpc-cni `cni`)와 05-eks-node(노드 addon 역할)가 같이 씀
############################################################
data "aws_partition" "current" {}
data "aws_region" "current" {}
data "aws_caller_identity" "current" {}

locals {
  pod_template_vars = {
    partition       = data.aws_partition.current.partition
    log_group_arns  = jsonencode([for a in var.log_group_arns : "${a}:*"]) # fluentbit: Pod·노드 로그 그룹에 쓰기만
    ebs_kms_key_arn = coalesce(var.ebs_kms_key_arn, "-")
    zone_id         = coalesce(var.private_zone_id, "-")
    opensearch_arn  = coalesce(var.opensearch_arn, "-") # fluentbit: OpenSearch 쓰기 (IAM aoss:APIAccessAll + 05-eks-node data access 정책)
    cluster_name    = var.cluster_name                  # ca: 이 클러스터 노드그룹 ASG(태그 k8s.io/cluster-autoscaler/<클러스터> = owned)만 조정
    region          = data.aws_region.current.region
    account_id      = data.aws_caller_identity.current.account_id
    # karpenter: 노드 역할 PassRole, 중단 알림 큐 읽기 (인스턴스 프로필은 Terraform이 미리 만들어 생성·삭제 권한 없음)
    karpenter_node_role_arn = coalesce(var.karpenter.node_role_arn, "-")
    karpenter_queue_arn     = coalesce(var.karpenter.queue_arn, "-")
    keda_statements         = local.keda_statements
  }
}

module "pod_role" {
  source   = "../../../aws-iac-terraform-module/module/security/aws-iam-workload/role"
  for_each = var.pod_roles

  name               = "${var.np}-role-pod${each.key}-01"
  description        = "EKS Pod Identity role (${each.key}) for ${var.cluster_name}"
  assume_role_policy = templatefile("${path.module}/policies/pod-trust.json.tftpl", {})

  common_tags   = var.common_tags
  resource_tags = var.resource_tags
  site          = var.site
  stack         = var.name
  key_target    = "pod${each.key}"
}

module "pod_role_policy" {
  source   = "../../../aws-iac-terraform-module/module/security/aws-iam-workload/role-policy-attachment"
  for_each = { for k, r in var.pod_roles : k => r if length(r.policy_arns) > 0 }

  role_name   = module.pod_role[each.key].name
  policy_arns = { for i, a in each.value.policy_arns : tostring(i) => a }
}

module "pod_role_inline" {
  source   = "../../../aws-iac-terraform-module/module/security/aws-iam-workload/role-policy"
  for_each = { for k, r in var.pod_roles : k => r if r.template != null }

  role_name = module.pod_role[each.key].name
  policies = {
    "${var.np}-pod${each.key}" = templatefile("${path.module}/policies/pod-${each.value.template}.json.tftpl", local.pod_template_vars)
  }
}

locals {
  # 역할 ARN: 정책을 붙인 뒤에 쓰이도록 정책 모듈 출력을 같이 참조 (depends_on 없이)
  pod_role_arns = {
    for k, r in var.pod_roles : k => (
      length(concat(values(try(module.pod_role_policy[k].policy_arns, {})), try(module.pod_role_inline[k].names, []))) >= 0 ? module.pod_role[k].arn : module.pod_role[k].arn
    )
  }
}
