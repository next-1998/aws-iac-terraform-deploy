############################################################
# Pod Identity 역할 <np>-role-pod<키>-01 (addon·앱 Pod 권한)
#   노드 IMDS를 쓰지 않고 Pod마다 필요한 권한만 줌. 연결(서비스 계정 ↔ 역할)은 addon 모듈의 pod_identity_associations
############################################################
locals {
  pod_template_vars = {
    partition       = data.aws_partition.current.partition
    log_group_arns  = jsonencode([for k, m in module.log_group : "${m.arn}:*" if startswith(k, "pod_") || k == "node"])
    ebs_kms_key_arn = coalesce(var.ebs_kms_key_arn, "-")
    zone_id         = coalesce(try(var.network.dns.private_zone_id, null), "-")
    opensearch_arn  = coalesce(var.opensearch_arn, "-") # fluentbit: OpenSearch 쓰기 (IAM aoss:APIAccessAll + 04-eks data access 정책)
  }
}

module "pod_role" {
  source   = "../../../aws-iac-terraform-module/module/security/aws-iam-workload/role"
  for_each = var.pod_roles

  name               = "${local.np}-role-pod${each.key}-01"
  description        = "EKS Pod Identity role (${each.key}) for ${local.cluster_name}"
  assume_role_policy = templatefile("${path.module}/policies/pod-trust.json.tftpl", {})

  common_tags   = var.common_tags
  resource_tags = local.resource_tags
  site          = local.site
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
    "${local.np}-pod${each.key}" = templatefile("${path.module}/policies/pod-${each.value.template}.json.tftpl", local.pod_template_vars)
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
