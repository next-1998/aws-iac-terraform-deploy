locals {
  base    = var.network.base
  subnets = var.network.subnets
  routing = var.network.routing

  site          = local.base.site
  np            = local.base.name_prefix
  resource_tags = local.base.resource_tags
  azs           = local.base.azs
  cluster_name  = "${local.np}-eks-${var.cluster_key}-01"

  ############################################################
  # EKS 노드 서브넷 (사용자 결정: 클러스터 단계가 내부 대역 4칸을 모두 만듦)
  #   내부 대역 EKS 칸(01-network subnets.internal_groups.eks, AZ당 /21)의 고정 자리
  #     [0] mgmt /24, [1] 예비 /24, [2-3] svc1 /23, [4-5] svc2 /23, [6-7] svc3 /23
  #   노드그룹은 05-eks-node가 계약 값(slot_subnet_ids)으로 받음. 같은 칸을 쓰는 노드그룹은 서브넷을 같이 씀
  #   routable 배치(태그 Use-eks-<노드그룹> 서브넷)는 05-eks-node가 노드그룹마다 조회
  #   내부 대역이 없으면 칸 서브넷이 없음 → 05-eks-node가 태그 서브넷이 없는 노드그룹을 plan에서 막음
  #
  # 컨트롤 플레인 ENI 서브넷
  #   1) 태그 Use-eks-<control_plane_node_group> = true + Tier = private 서브넷이 AZ마다 있으면 → 그 서브넷 (routable)
  #   2) 없으면 → 내부 대역 mgmt 칸
  #   3) 둘 다 없으면 → 04-eks가 plan에서 막음
  ############################################################
  slot_bits = {
    mgmt = { bits = 3, netnum = 0 } # /21 → /24
    svc1 = { bits = 2, netnum = 1 } # /21 → /23
    svc2 = { bits = 2, netnum = 2 }
    svc3 = { bits = 2, netnum = 3 }
  }
  eks_group_cidrs = try(local.subnets.internal_groups.eks, {})

  own_subnets = merge([
    for s, b in local.slot_bits : {
      for az in local.azs : "${s}_${az}" => {
        slot = s
        az   = az
        cidr = cidrsubnet(local.eks_group_cidrs[az], b.bits, b.netnum)
        name = "${local.np}-sbn-eks${s}-01-${local.base.az_short[az]}"
        key  = "eks${s}_${local.base.az_short[az]}"
      } if contains(keys(local.eks_group_cidrs), az)
    }
  ]...)

  # 칸 → AZ → 서브넷 ID·CIDR (05-eks-node 계약)
  slot_subnet_ids   = { for s, b in local.slot_bits : s => { for az in local.azs : az => module.subnet["${s}_${az}"].vpc_subnet[0].id if contains(keys(local.own_subnets), "${s}_${az}") } }
  slot_subnet_cidrs = { for s, b in local.slot_bits : s => { for az in local.azs : az => local.own_subnets["${s}_${az}"].cidr if contains(keys(local.own_subnets), "${s}_${az}") } }

  cp_ekscp              = module.cp_ekscp_use.mode == "tagged"
  cp_tagged             = local.cp_ekscp || module.cp_subnet_use.mode == "tagged"
  cp_subnet_source      = local.cp_ekscp ? "ekscp" : (module.cp_subnet_use.mode == "tagged" ? "node_group" : "internal")
  cp_subnet_ids         = local.cp_ekscp ? module.cp_ekscp_use.subnet_ids : (local.cp_tagged ? module.cp_subnet_use.subnet_ids : local.slot_subnet_ids.mgmt)
  control_plane_subnets = [for az in local.azs : local.cp_subnet_ids[az] if contains(keys(local.cp_subnet_ids), az)]
  cp_missing_azs        = [for az in local.azs : az if !contains(keys(local.cp_subnet_ids), az)]

  rt_azs = distinct([for k, s in local.own_subnets : s.az])
}
