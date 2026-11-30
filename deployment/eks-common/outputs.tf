############################################################
# eks-cluster, eks-nodegroup, eks-addons가 받는 값 + 04-eks가 plan에서 검사하는 값
############################################################
locals {
  usable_ips = { for p in range(16, 29) : tostring(p) => pow(2, 32 - p) - 5 } # AWS가 서브넷마다 5개 예약
}

output "contract" {
  value = {
    network        = var.network
    cluster_name   = local.cluster_name
    cluster_key    = var.cluster_key
    np             = local.np
    site           = local.site
    vpc_name       = local.base.vpc_name
    resource_tags  = local.resource_tags
    azs            = local.azs
    kms_key_arn    = local.eks_kms_key_arn
    kms_key_source = local.local_eks_key ? "local" : "central"
    cluster_role   = module.cluster_role.arn
    # 클러스터 역할 정책 이름 (클러스터가 정책 연결 뒤에 만들어지도록 eks-cluster가 값으로 참조)
    cluster_role_policies = concat(values(module.cluster_role_policy.policy_arns), module.cluster_role_kms.names)
    cluster_sg_id         = module.sg.securitygroup_id
    # 컨트롤 플레인 로그 그룹 이름 (클러스터가 로그 그룹 뒤에 만들어지도록 eks-cluster가 이 값에서 이름을 꺼냄)
    control_plane_log_group = module.log_group["control_plane"].name
    log_groups              = { for k, m in module.log_group : k => { name = m.name, arn = m.arn } }
    log_namespaces          = var.log_namespaces
    control_plane_subnets   = local.control_plane_subnets
    ng_subnet_ids           = local.ng_subnet_ids
    ng_subnet_cidrs         = local.ng_subnet_cidrs
    ng_tagged               = local.ng_tagged
    # 서브넷마다 쓸 수 있는 IP 수 (노드 수 검사)
    ng_usable_ips = { for ng, cs in local.ng_subnet_cidrs : ng => { for az, c in cs : az => lookup(local.usable_ips, split("/", c)[1], 0) if c != null } }
    eksadm        = var.eksadm
    pod_role_arns = local.pod_role_arns # Pod Identity 역할 키 → ARN
  }
}

output "missing" {
  description = "노드그룹 → 서브넷이 없는 AZ (태그 Use-eks-<노드그룹> 서브넷도, 내부 대역도 없음)"
  value       = { for ng, azs in local.ng_missing_azs : ng => azs if length(azs) > 0 }
}

output "mgmt_node_group" {
  value = local.mgmt_node_group
}
