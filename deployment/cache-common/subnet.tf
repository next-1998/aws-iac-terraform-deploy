############################################################
# 캐시 서브넷: 용도 태그(Use-cache) 서브넷을 찾고, 없으면 자기 서브넷 + AZ별 라우트 테이블
#   자기 서브넷은 내부 대역(100.64) 고정 칸이라 VPC 안에서만 접근 → 경로는 local만 (인터넷·사내망·peering 경로 없음)
#   사내망·peering에서 접근해야 하면 cache_placement = "routable" + routable 대역 Use-cache 태그 서브넷 (01-network purpose_subnets)
############################################################
module "subnet_use" {
  source = "../../../aws-iac-terraform-module/module/_subnet_use_lookup"

  label           = "캐시 서브넷"
  vpc_id          = local.base.vpc_id
  azs             = local.azs
  use             = "cache"
  tier            = "private"
  own_name_prefix = "${local.np}-sbn-cache-"
  need_cidrs      = true
}

module "subnet" {
  source   = "../../../aws-iac-terraform-module/module/network/aws-sbn-workload"
  for_each = local.own_subnets

  name                    = "${local.np}-sbn-cache-01-${local.base.az_short[each.value.az]}"
  vpc_id                  = local.base.vpc_id
  azs                     = each.value.az
  subnet_cidr_block       = [each.value.cidr]
  tier                    = "private"
  map_public_ip_on_launch = false

  common_tags   = var.common_tags
  resource_tags = local.resource_tags # Use-cache 태그를 달지 않음 (달면 다음 plan에서 자기 서브넷을 태그 서브넷으로 보고 옮기려 함)
  site          = local.site
  stack         = var.name
  key_target    = each.value.key
}

module "rt" {
  source   = "../../../aws-iac-terraform-module/module/network/aws-rt-workload/routetable"
  for_each = local.own_subnets

  name   = "${local.np}-rtb-cache-01-${local.base.az_short[each.key]}"
  vpc_id = local.base.vpc_id

  common_tags   = var.common_tags
  resource_tags = local.resource_tags
  site          = local.site
  stack         = var.name
  key_target    = each.value.key
}

module "rt_association" {
  source   = "../../../aws-iac-terraform-module/module/network/aws-rt-workload/association"
  for_each = local.own_subnets

  route_table_id = module.rt[each.key].vpc_rt.id
  subnet_ids     = { (each.key) = module.subnet[each.key].vpc_subnet[0].id }
}

# 접근 허용 대역: 태그 Access-cache = true 서브넷 (03-compute ec2 서브넷 등). plan 때 조회
#   그 서브넷이 나중에 생기면 03-cache를 다시 apply해야 SG 규칙에 들어감
data "aws_subnets" "access_cache" {
  filter {
    name   = "vpc-id"
    values = [local.base.vpc_id]
  }
  filter {
    name   = "tag:Access-cache"
    values = ["true"]
  }
}

data "aws_subnet" "access_cache" {
  for_each = toset(data.aws_subnets.access_cache.ids)
  id       = each.value
}

# 캐시 서브넷 그룹 (모든 캐시가 같이 씀). 서브넷이 하나도 없으면 만들지 않고 03-cache가 plan에서 막음
module "subnet_group" {
  source = "../../../aws-iac-terraform-module/module/cache/aws-elasticache-workload/subnet-group"
  count  = length(local.subnet_ids) > 0 ? 1 : 0

  name       = "${local.np}-cache-sng-main-01"
  subnet_ids = [for az in local.azs : local.subnet_ids[az] if contains(keys(local.subnet_ids), az)]

  common_tags   = var.common_tags
  resource_tags = local.resource_tags
  site          = local.site
  stack         = var.name
  key_target    = "main"
}
