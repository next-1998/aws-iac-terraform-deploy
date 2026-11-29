############################################################
# EFS 서브넷: 용도 태그(Use-efs) 서브넷을 찾고, 없으면 자기 서브넷 + AZ별 라우트 테이블
#   인터넷 경로 없음. 사내망 대역 → TGW, peering 대역 → peering (사내망에서 마운트할 때 돌아가는 경로)
############################################################
module "subnet_use" {
  source = "../../../aws-iac-terraform-module/module/_subnet_use_lookup"

  label           = "EFS 서브넷"
  vpc_id          = local.base.vpc_id
  azs             = local.azs
  use             = "efs"
  tier            = "private"
  own_name_prefix = "${local.np}-sbn-efs-"
  need_cidrs      = true
}

module "subnet" {
  source   = "../../../aws-iac-terraform-module/module/network/aws-sbn-workload"
  for_each = local.own_subnets

  name                    = "${local.np}-sbn-efs-01-${local.base.az_short[each.value.az]}"
  vpc_id                  = local.base.vpc_id
  azs                     = each.value.az
  subnet_cidr_block       = [each.value.cidr]
  tier                    = "private"
  map_public_ip_on_launch = false

  common_tags   = var.common_tags
  resource_tags = merge(local.resource_tags, { "Use-efs" = "true" })
  site          = local.site
  stack         = var.name
  key_target    = each.value.key
}

module "rt" {
  source   = "../../../aws-iac-terraform-module/module/network/aws-rt-workload/routetable"
  for_each = local.own_subnets

  name   = "${local.np}-rtb-efs-01-${local.base.az_short[each.key]}"
  vpc_id = local.base.vpc_id

  common_tags   = var.common_tags
  resource_tags = local.resource_tags
  site          = local.site
  stack         = var.name
  key_target    = each.value.key
}

module "rt_corp" {
  source   = "../../../aws-iac-terraform-module/module/network/aws-rt-workload/route"
  for_each = local.corp_routes ? local.own_subnets : {}

  vpc_rt_id        = module.rt[each.key].vpc_rt.id
  route_cidr_block = local.routing.corp_cidrs
  route_type       = "transit_gateway"
  route            = { transit_gateway_id = local.routing.tgw_id }
}

module "rt_peering" {
  source = "../../../aws-iac-terraform-module/module/network/aws-rt-workload/route"
  for_each = {
    for pair in setproduct(keys(local.own_subnets), keys(local.routing.peerings)) : "${pair[0]}_${pair[1]}" => { az = pair[0], peering = pair[1] }
  }

  vpc_rt_id        = module.rt[each.value.az].vpc_rt.id
  route_cidr_block = local.routing.peerings[each.value.peering].cidrs
  route_type       = "vpc_peering_connection"
  route            = { vpc_peering_connection_id = local.routing.peerings[each.value.peering].peering_connection_id }
}

module "rt_association" {
  source   = "../../../aws-iac-terraform-module/module/network/aws-rt-workload/association"
  for_each = local.own_subnets

  route_table_id = module.rt[each.key].vpc_rt.id
  subnet_ids     = { (each.key) = module.subnet[each.key].vpc_subnet[0].id }
}

# 자기 서브넷 CIDR 검사 (모든 AZ, VPC 대역 안, 기존 서브넷과 겹침)
module "subnet_check" {
  source = "../../../aws-iac-terraform-module/module/_subnet_cidr_check"
  count  = !local.use_tagged && var.subnet_cidrs != null ? 1 : 0

  label           = "EFS 서브넷 (02-efs efs_subnet_cidrs)"
  vpc_id          = local.base.vpc_id
  vpc_cidrs       = local.base.vpc_cidrs
  azs             = local.azs
  cidrs           = { for az, s in local.own_subnets : az => s.cidr }
  own_name_prefix = "${local.np}-sbn-efs-"
}

# 접근 허용 대역: 태그 Access-efs = true 서브넷 (03-compute ec2 서브넷 등). plan 때 조회
#   그 서브넷이 나중에 생기면 02-efs를 다시 apply해야 SG 규칙에 들어감
data "aws_subnets" "access_efs" {
  filter {
    name   = "vpc-id"
    values = [local.base.vpc_id]
  }
  filter {
    name   = "tag:Access-efs"
    values = ["true"]
  }
}

data "aws_subnet" "access_efs" {
  for_each = toset(data.aws_subnets.access_efs.ids)
  id       = each.value
}
