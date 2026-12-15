############################################################
# EKS 노드 서브넷: 내부 대역 EKS 4칸(mgmt, svc1~3) 자기 서브넷 + AZ별 라우트 테이블 (노드그룹과 무관하게 항상)
#   노드그룹별 routable 서브넷(태그 Use-eks-<노드그룹>)은 05-eks-node가 조회
#   자기 서브넷은 내부 대역(100.64.0.0/16)이라 사내망에 직접 라우팅되지 않음
#     0.0.0.0/0   → 같은 AZ의 public NAT    (01-network enable_public일 때. 아니면 인터넷 경로 없음)
#     사내망·peering 대역 → 같은 AZ의 private NAT (01-network private NAT가 있을 때. 내부 대역 → routable로 변환)
#     S3/DynamoDB gateway endpoint 연결 (ECR 이미지 레이어는 S3에서 받음)
############################################################

# 컨트롤 플레인 ENI 서브넷 (routable 리소스는 태그로 고름): 고르는 순서
#   1) 태그 Use-ekscp 서브넷 (01-network purpose_subnets use = ["ekscp"]): 컨트롤 플레인 전용. VPC 밖(GitLab Runner·사내망)에서 TGW로 API에 붙을 때
#   2) 태그 Use-eks-<control_plane_node_group> 서브넷 (그 노드그룹과 같은 서브넷)
#   3) 내부 대역 mgmt 칸 (VPC 안 eksadm에서만 API에 닿음)
module "cp_ekscp_use" {
  source = "../../../aws-iac-terraform-module/module/_subnet_use_lookup"

  label      = "EKS 컨트롤 플레인 전용 서브넷 (Use-ekscp)"
  vpc_id     = local.base.vpc_id
  azs        = local.azs
  use        = "ekscp"
  tier       = "private"
  need_cidrs = false
}

# 고른 컨트롤 플레인 서브넷의 빈 IP (Use-ekscp일 때만, 04-eks check cp_free_ips 경고용). EKS는 서브넷마다 빈 IP 6개 이상 필요 (권장 16개)
data "aws_subnet" "cp_ekscp" {
  for_each = module.cp_ekscp_use.subnet_ids
  id       = each.value
}


module "cp_subnet_use" {
  source = "../../../aws-iac-terraform-module/module/_subnet_use_lookup"

  label           = "EKS 컨트롤 플레인 서브넷 (노드그룹 ${var.control_plane_node_group})"
  vpc_id          = local.base.vpc_id
  azs             = local.azs
  use             = "eks-${var.control_plane_node_group}"
  tier            = "private"
  own_name_prefix = "${local.np}-sbn-eksmgmt-"
  need_cidrs      = false
}

module "subnet" {
  source   = "../../../aws-iac-terraform-module/module/network/aws-sbn-workload"
  for_each = local.own_subnets

  name                    = each.value.name
  vpc_id                  = local.base.vpc_id
  azs                     = each.value.az
  subnet_cidr_block       = [each.value.cidr]
  tier                    = "private"
  map_public_ip_on_launch = false

  common_tags   = var.common_tags
  resource_tags = local.resource_tags # Use-eks-* 태그를 달지 않음 (달면 다음 plan에서 태그 서브넷으로 보고 옮기려 함)
  site          = local.site
  stack         = var.name
  key_target    = each.value.key
}

module "rt" {
  source   = "../../../aws-iac-terraform-module/module/network/aws-rt-workload/routetable"
  for_each = toset(local.rt_azs)

  name   = "${local.np}-rtb-eks-01-${local.base.az_short[each.key]}"
  vpc_id = local.base.vpc_id

  common_tags   = var.common_tags
  resource_tags = local.resource_tags
  site          = local.site
  stack         = var.name
  key_target    = "eks_${local.base.az_short[each.key]}"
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
  for_each = local.routing.has_private_nat && length(local.routing.corp_cidrs) > 0 ? toset(local.rt_azs) : toset([])

  vpc_rt_id        = module.rt[each.key].vpc_rt.id
  route_cidr_block = local.routing.corp_cidrs
  route_type       = "nat_gateway"
  route            = { nat_gateway_id = local.routing.private_nat_ids[each.key] }
}

module "rt_peering_nat" {
  source = "../../../aws-iac-terraform-module/module/network/aws-rt-workload/route"
  for_each = local.routing.has_private_nat ? {
    for pair in setproduct(local.rt_azs, keys(local.routing.peerings)) : "${pair[0]}_${pair[1]}" => { az = pair[0], peering = pair[1] }
  } : {}

  vpc_rt_id        = module.rt[each.value.az].vpc_rt.id
  route_cidr_block = local.routing.peerings[each.value.peering].cidrs
  route_type       = "nat_gateway"
  route            = { nat_gateway_id = local.routing.private_nat_ids[each.value.az] }
}

module "rt_association" {
  source   = "../../../aws-iac-terraform-module/module/network/aws-rt-workload/association"
  for_each = toset(local.rt_azs)

  route_table_id = module.rt[each.key].vpc_rt.id
  subnet_ids     = { for k, s in local.own_subnets : k => module.subnet[k].vpc_subnet[0].id if s.az == each.key }
}

module "rt_gateway_endpoint" {
  source   = "../../../aws-iac-terraform-module/module/network/aws-rt-workload/endpoint-association"
  for_each = toset(local.rt_azs)

  route_table_id = module.rt[each.key].vpc_rt.id
  endpoint_ids   = var.network.endpoints.gateway
}
