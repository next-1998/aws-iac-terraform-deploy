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
  # 노드그룹 서브넷 (노드그룹마다)
  #   1) 태그 Use-eks-<노드그룹> = true + Tier = private 서브넷이 AZ마다 있으면 → 그 서브넷 (routable 배치는 이 방법으로)
  #   2) 없으면 → 내부 대역 EKS 칸(01-network subnets.internal_groups.eks, AZ당 /21)의 고정 자리 (자기 서브넷)
  #        [0] mgmt /24, [1] 예비 /24, [2-3] svc1 /23, [4-5] svc2 /23, [6-7] svc3 /23
  #      같은 칸을 쓰는 노드그룹은 서브넷을 같이 씀
  #   3) 내부 대역도 없으면 → 04-eks가 plan에서 막음
  #   컨트롤 플레인 ENI는 mgmt 칸 노드그룹의 서브넷에 둠
  ############################################################
  slot_bits = {
    mgmt = { bits = 3, netnum = 0 } # /21 → /24
    svc1 = { bits = 2, netnum = 1 } # /21 → /23
    svc2 = { bits = 2, netnum = 2 }
    svc3 = { bits = 2, netnum = 3 }
  }
  eks_group_cidrs = try(local.subnets.internal_groups.eks, {})

  ng_tagged = { for ng, s in var.node_groups : ng => module.subnet_use[ng].mode == "tagged" }

  own_slots = distinct([for ng, s in var.node_groups : s if !local.ng_tagged[ng]])
  own_subnets = merge([
    for s in local.own_slots : {
      for az in local.azs : "${s}_${az}" => {
        slot = s
        az   = az
        cidr = cidrsubnet(local.eks_group_cidrs[az], local.slot_bits[s].bits, local.slot_bits[s].netnum)
        name = "${local.np}-sbn-eks${s}-01-${local.base.az_short[az]}"
        key  = "eks${s}_${local.base.az_short[az]}"
      } if contains(keys(local.eks_group_cidrs), az)
    }
  ]...)

  # 노드그룹 → AZ → 서브넷 ID·CIDR
  ng_subnet_ids = {
    for ng, s in var.node_groups : ng => (
      local.ng_tagged[ng] ? module.subnet_use[ng].subnet_ids :
      { for az in local.azs : az => module.subnet["${s}_${az}"].vpc_subnet[0].id if contains(keys(local.own_subnets), "${s}_${az}") }
    )
  }
  ng_subnet_cidrs = {
    for ng, s in var.node_groups : ng => (
      local.ng_tagged[ng] ? module.subnet_use[ng].subnet_cidrs :
      { for az in local.azs : az => local.own_subnets["${s}_${az}"].cidr if contains(keys(local.own_subnets), "${s}_${az}") }
    )
  }
  ng_missing_azs = {
    for ng, ids in local.ng_subnet_ids : ng => [for az in local.azs : az if !contains(keys(ids), az)]
  }

  mgmt_node_group = try(sort([for ng, s in var.node_groups : ng if s == "mgmt"])[0], null)
  # mgmt 칸 노드그룹이 없으면 04-eks가 plan에서 막음 (여기서는 다른 노드그룹 서브넷으로 계산만 이어감)
  cp_node_group         = coalesce(local.mgmt_node_group, try(sort(keys(var.node_groups))[0], "-"))
  control_plane_subnets = [for az in local.azs : local.ng_subnet_ids[local.cp_node_group][az] if contains(keys(try(local.ng_subnet_ids[local.cp_node_group], {})), az)]

  rt_azs = distinct([for k, s in local.own_subnets : s.az])
}
