############################################################
# eks-nodegroup, eks-addons가 받는 값 (예전 eks-common contract와 같은 이름) + 05-eks-node가 plan에서 검사하는 값
############################################################
output "contract" {
  value = {
    network         = var.network
    cluster_name    = local.cluster_name
    cluster_key     = var.cluster.cluster_key
    np              = local.np
    site            = local.site
    vpc_name        = local.base.vpc_name
    resource_tags   = local.resource_tags
    azs             = local.azs
    log_groups      = { for k, m in module.log_group : k => { name = m.name, arn = m.arn } }
    log_namespaces  = var.log_namespaces
    ng_subnet_ids   = local.ng_subnet_ids
    ng_subnet_cidrs = local.ng_subnet_cidrs
    ng_tagged       = local.ng_tagged
    ng_usable_ips   = local.ng_usable_ips
    eksadm          = var.eksadm
  }
}

output "missing" {
  description = "노드그룹 → 서브넷이 없는 AZ (태그 Use-eks-<노드그룹> 서브넷도, 04-eks 내부 대역 칸도 없음)"
  value       = { for ng, azs in local.ng_missing_azs : ng => azs if length(azs) > 0 }
}

output "mgmt_node_group" {
  value = local.mgmt_node_group
}

output "pod_log_group_arns" {
  description = "fluent-bit가 쓸 Pod·노드 로그 그룹 ARN (eks-pod-roles fluentbit 템플릿)"
  value       = [for k, m in module.log_group : m.arn if startswith(k, "pod_") || k == "node"]
}
