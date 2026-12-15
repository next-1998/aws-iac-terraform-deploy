############################################################
# eks-cluster가 받는 값 + 04-eks 계약(05-eks-node가 읽음) + 04-eks가 plan에서 검사하는 값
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
    control_plane_subnets   = local.control_plane_subnets
    control_plane_tagged    = local.cp_tagged
    # 컨트롤 플레인 서브넷 출처: ekscp (Use-ekscp, VPC 밖에서 닿음) | node_group (Use-eks-<노드그룹>) | internal (내부 대역 mgmt 칸, VPC 안에서만)
    control_plane_source = local.cp_subnet_source
    # 칸 → AZ → 서브넷 ID·CIDR·쓸 수 있는 IP 수 (05-eks-node가 노드그룹 서브넷·노드 수 검사에 씀)
    slot_subnet_ids   = local.slot_subnet_ids
    slot_subnet_cidrs = local.slot_subnet_cidrs
    slot_usable_ips   = { for s, cs in local.slot_subnet_cidrs : s => { for az, c in cs : az => lookup(local.usable_ips, split("/", c)[1], 0) } }
    eksadm            = var.eksadm
  }
}

output "cp_missing_azs" {
  description = "컨트롤 플레인 서브넷이 없는 AZ (태그 Use-eks-<control_plane_node_group> 서브넷도, 내부 대역도 없음)"
  value       = local.cp_missing_azs
}

output "sg_base_rules" {
  description = "코드에 있는 클러스터 SG 기본 규칙 (<sg>|<방향>|<프로토콜>|<from>|<to>|<대상>). eksadm이 있으면 API 443 ← eksadm"
  value       = local.base_signatures
}

output "cp_free_ips" {
  description = "컨트롤 플레인 전용 서브넷(Use-ekscp)의 서브넷 ID → 빈 IP 수 (Use-ekscp가 아니면 빈 값). 04-eks가 6개 미만이면 경고"
  value       = { for az, s in data.aws_subnet.cp_ekscp : s.id => s.available_ip_address_count }
}
