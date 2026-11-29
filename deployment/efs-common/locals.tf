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
  #   자기 서브넷: subnet_cidrs (02-efs efs_subnet_cidrs). 이미 만들었으면 계속 그것을 씀 (위치가 바뀌지 않게)
  ############################################################
  use_tagged = module.subnet_use.mode == "tagged"
  own_subnets = local.use_tagged || var.subnet_cidrs == null ? {} : {
    for az in local.azs : az => { az = az, cidr = var.subnet_cidrs[local.base.az_short[az]], key = "${local.key}_${local.base.az_short[az]}" }
    if contains(keys(var.subnet_cidrs), local.base.az_short[az])
  }
  mount_subnet_ids = local.use_tagged ? module.subnet_use.subnet_ids : { for az, s in local.own_subnets : az => module.subnet[az].vpc_subnet[0].id }
  mount_cidrs      = local.use_tagged ? module.subnet_use.subnet_cidrs : { for az, s in local.own_subnets : az => s.cidr }
  mount_names      = local.use_tagged ? module.subnet_use.subnet_names : { for az, s in local.own_subnets : az => "${local.np}-sbn-efs-01-${local.base.az_short[az]}" }

  corp_routes = local.routing.has_tgw && length(local.routing.corp_cidrs) > 0
}
