locals {
  base    = var.network.base
  subnets = var.network.subnets
  routing = var.network.routing

  site          = local.base.site
  np            = local.base.name_prefix
  key           = replace(var.name, "-", "_")
  resource_tags = local.base.resource_tags
  azs           = local.base.azs

  ############################################################
  # EFS 마운트 서브넷
  #   용도 태그: 이 VPC에서 Use-efs = true + Tier = private 서브넷 (AZ마다 하나, plan 때 조회). 있으면 자기 서브넷을 만들지 않음
  #   자기 서브넷 (태그 서브넷이 없을 때): 내부 대역 고정 칸 (01-network subnets.internal.efs, AZ당 /26). 자기 서브넷이 있는데 태그 서브넷이 생기면 태그 서브넷으로 옮김 (plan 경고)
  #   내부 대역도 없으면 서브넷을 만들지 않고 02-efs가 plan에서 막음
  ############################################################
  use_tagged = module.subnet_use.mode == "tagged"
  own_subnets = local.use_tagged ? {} : {
    for az in local.azs : az => { az = az, cidr = local.subnets.internal.efs[az], key = "${local.key}_${local.base.az_short[az]}" }
    if try(local.subnets.internal.efs[az], null) != null
  }
  mount_subnet_ids = local.use_tagged ? module.subnet_use.subnet_ids : { for az, s in local.own_subnets : az => module.subnet[az].vpc_subnet[0].id }
  mount_cidrs      = local.use_tagged ? module.subnet_use.subnet_cidrs : { for az, s in local.own_subnets : az => s.cidr }
  mount_names      = local.use_tagged ? module.subnet_use.subnet_names : { for az, s in local.own_subnets : az => "${local.np}-sbn-efs-01-${local.base.az_short[az]}" }

  corp_routes = local.routing.has_tgw && length(local.routing.corp_cidrs) > 0
}
