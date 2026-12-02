locals {
  base      = var.network.base
  subnets   = var.network.subnets
  endpoints = var.network.endpoints

  site          = local.base.site
  np            = local.base.name_prefix
  resource_tags = local.base.resource_tags
  azs           = local.base.azs

  # 이름 (컬렉션·정책·VPC endpoint 모두 32자 이하, 03-opensearch가 plan에서 검사)
  collection_name = "${local.np}-os-${var.key}-01"
  names = {
    collection = local.collection_name
    encryption = "${local.np}-os-${var.key}-enc"
    network    = "${local.np}-os-${var.key}-net"
    retention  = "${local.np}-os-${var.key}-ret"
    admin      = "${local.np}-os-${var.key}-adm"
    vpce       = "${local.np}-vpce-aoss-01"
  }

  # VPC endpoint는 01-network의 VPC endpoint 서브넷·공용 SG(VPC 대역에서 443)에 둠
  vpce_subnet_ids = [for az in local.azs : local.subnets.ids.vpce[az] if try(local.subnets.ids.vpce[az], null) != null]
  vpce_sg_id      = try(local.endpoints.vpce_sg_id, null)
}
