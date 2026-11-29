############################################################
# EC2 서브넷 + AZ별 라우트 테이블
#   CIDR은 01-network가 계산한 값을 그대로 씁니다 (배치 규칙은 network-base/layout.tf).
#
#   0.0.0.0/0   → 같은 AZ의 public NAT   (01-network enable_public일 때. 아니면 인터넷 경로 없음)
#   사내망 대역 → TGW                    (01-network tgw_id가 있을 때)
#   peering 대역 → peering               (01-network peerings)
############################################################

module "subnet" {
  source   = "../../../aws-iac-terraform-module/module/network/aws-sbn-workload"
  for_each = local.all_subnets

  name                    = contains(keys(local.standard_subnets), each.key) ? "${local.np}-sbn-ec2-01-${local.base.az_short[each.value.az]}" : "${local.np}-sbn-${each.key}-01"
  vpc_id                  = local.base.vpc_id
  azs                     = each.value.az
  subnet_cidr_block       = [each.value.cidr]
  tier                    = "private"
  map_public_ip_on_launch = false

  common_tags = var.common_tags
  # Access-<종류> = true: 이 서브넷에서 그 종류(db, efs …)에 접근 → 그 리소스가 이 대역을 SG에서 허용
  resource_tags = merge(local.resource_tags, { for a in var.subnet_access : "Access-${a}" => "true" })
  site          = local.site
  stack         = var.name
  key_target    = each.value.key
}

module "rt" {
  source   = "../../../aws-iac-terraform-module/module/network/aws-rt-workload/routetable"
  for_each = toset(local.rt_azs)

  name   = "${local.np}-rtb-ec2-01-${local.base.az_short[each.key]}"
  vpc_id = local.base.vpc_id

  common_tags   = var.common_tags
  resource_tags = local.resource_tags
  site          = local.site
  stack         = var.name
  key_target    = "${local.key}_${local.base.az_short[each.key]}"
}

module "rt_internet" {
  source   = "../../../aws-iac-terraform-module/module/network/aws-rt-workload/route"
  for_each = local.routing.has_public ? toset(local.rt_azs) : toset([])

  vpc_rt_id        = module.rt[each.key].vpc_rt.id
  route_cidr_block = ["0.0.0.0/0"]
  route_type       = "nat_gateway"
  route            = { nat_gateway_id = local.routing.public_nat_ids[each.key] }
}

module "rt_corp" {
  source   = "../../../aws-iac-terraform-module/module/network/aws-rt-workload/route"
  for_each = local.corp_routes ? toset(local.rt_azs) : toset([])

  vpc_rt_id        = module.rt[each.key].vpc_rt.id
  route_cidr_block = local.routing.corp_cidrs
  route_type       = "transit_gateway"
  route            = { transit_gateway_id = local.routing.tgw_id }
}

module "rt_peering" {
  source = "../../../aws-iac-terraform-module/module/network/aws-rt-workload/route"
  for_each = {
    for pair in setproduct(local.rt_azs, keys(local.routing.peerings)) : "${pair[0]}_${pair[1]}" => { az = pair[0], peering = pair[1] }
  }

  vpc_rt_id        = module.rt[each.value.az].vpc_rt.id
  route_cidr_block = local.routing.peerings[each.value.peering].cidrs
  route_type       = "vpc_peering_connection"
  route            = { vpc_peering_connection_id = local.routing.peerings[each.value.peering].peering_connection_id }
}

module "rt_association" {
  source   = "../../../aws-iac-terraform-module/module/network/aws-rt-workload/association"
  for_each = toset(local.rt_azs)

  route_table_id = module.rt[each.key].vpc_rt.id
  subnet_ids     = { for k, s in local.all_subnets : k => module.subnet[k].vpc_subnet[0].id if s.az == each.key }
}

############################################################
# Gateway endpoint (S3, DynamoDB) 연결
#   endpoint는 01-network가 만들었고, 여기서는 이 stack의 라우트 테이블만 연결합니다.
############################################################
module "rt_gateway_endpoint" {
  source   = "../../../aws-iac-terraform-module/module/network/aws-rt-workload/endpoint-association"
  for_each = toset(local.rt_azs)

  route_table_id = module.rt[each.key].vpc_rt.id
  endpoint_ids   = var.network.endpoints.gateway
}

# EC2를 둘 서브넷 판단: 태그 Use-ec2 = true (Tier = private) 서브넷이 AZ마다 있으면 그것, 없으면 자기 서브넷
module "subnet_use" {
  source = "../../../aws-iac-terraform-module/module/_subnet_use_lookup"

  label           = "EC2 서브넷"
  vpc_id          = local.base.vpc_id
  azs             = local.azs
  use             = "ec2"
  tier            = "private"
  own_name_prefix = "${local.np}-sbn-ec2-"
  # 같은 실행에서 VPC를 만드는 테스트(tests/)에서는 끔 (VPC ID를 plan 때 몰라 조회 결과로 서브넷 수를 정할 수 없음)
  count = var.tag_lookup ? 1 : 0
}
