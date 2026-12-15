############################################################
# Route 53 Resolver inbound endpoint (resolver_inbound, 기본 꺼짐)
#   VPC 밖(DevOps GitLab Runner, 사내망)에서 이 VPC의 DNS를 조회하는 입구
#     - EKS 비공개 API 주소: EKS가 이 VPC에만 연결한 비공개 존 → 밖에서는 이 endpoint로만 조회
#     - 사이트 비공개 존(<site>.<root_domain>)
#   위치 (routable 리소스는 태그로 서브넷을 고름): 태그 Use-rslvin 용도 지정 서브넷 → 없으면 transit 서브넷
#     둘 다 사내망 → TGW 경로가 있어 응답이 돌아감 (vpce 서브넷은 local 경로만이라 쓰지 않음)
#   조회하는 쪽이 전달 규칙으로 이 IP를 씀 (DevOps: cicd 01-network dns_forwards, 사내망: 사내 DNS 조건부 전달)
############################################################
locals {
  rslv_in_on = var.resolver_inbound.enabled
  # 허용 대역: 지정하지 않으면 사내망(corp_cidrs) + peering 상대 대역
  rslv_in_cidrs = distinct(length(var.resolver_inbound.allowed_cidrs) > 0 ? var.resolver_inbound.allowed_cidrs : concat(var.corp_cidrs, flatten([for p in values(var.peerings) : p.cidrs])))
  # 서브넷: Use-rslvin 용도 지정 서브넷이 있으면 그것, 없으면 transit
  rslv_in_tagged     = contains(keys(local.purpose_for), "rslvin")
  rslv_in_subnet_ids = local.rslv_in_tagged ? [for az in local.layout_azs : local.purpose_for["rslvin"][az]] : [for az in local.layout_azs : local.subnet_ids.transit[az]]
  # 검사(checks.tf)를 통과할 때만 만듦
  rslv_in_ready = local.rslv_in_on && length(local.layout_azs) >= 2 && length(local.rslv_in_cidrs) > 0
}

module "rslv_in_sg" {
  source = "../../../aws-iac-terraform-module/module/security/aws-securitygroup-workload/security-group"
  count  = local.rslv_in_ready ? 1 : 0

  name        = "${var.name_prefix}-sg-rslvin-01"
  description = "Route 53 Resolver inbound (DNS from corp, DevOps)"
  vpc_id      = module.vpc.vpc.id

  common_tags   = var.common_tags
  resource_tags = local.resource_tags
  site          = var.site
  stack         = local.stack
  key_target    = "rslvin"
}

module "rslv_in_sg_ingress" {
  source = "../../../aws-iac-terraform-module/module/security/aws-securitygroup-workload/ingress-rule"
  rules = !local.rslv_in_ready ? {} : merge([
    for c in local.rslv_in_cidrs : {
      for p in ["tcp", "udp"] : "${p}|${c}" => {
        security_group_id = module.rslv_in_sg[0].securitygroup_id
        ip_protocol       = p
        from_port         = 53
        to_port           = 53
        cidr_ipv4         = c
        description       = "DNS ${upper(p)} from ${c}"
      }
    }
  ]...)
}

module "rslv_in" {
  source = "../../../aws-iac-terraform-module/module/network/aws-route53-workload/resolver_endpoint"
  count  = local.rslv_in_ready ? 1 : 0

  name               = "${var.name_prefix}-rslv-in-01"
  direction          = "INBOUND"
  subnet_ids         = local.rslv_in_subnet_ids
  security_group_ids = [module.rslv_in_sg[0].securitygroup_id]

  common_tags   = var.common_tags
  resource_tags = local.resource_tags
  site          = var.site
  stack         = local.stack
  key_target    = "rslvin"
}

output "resolver_inbound" {
  description = "Resolver inbound 설정 (확인·테스트용). IP는 contract.dns.resolver_inbound_ips"
  value = {
    enabled       = local.rslv_in_ready
    subnet_source = local.rslv_in_tagged ? "rslvin" : "transit" # 태그 Use-rslvin 서브넷 | transit
    subnet_ids    = local.rslv_in_ready ? local.rslv_in_subnet_ids : []
    allowed_cidrs = local.rslv_in_ready ? local.rslv_in_cidrs : []
    sg_rules      = local.rslv_in_ready ? sort(flatten([for c in local.rslv_in_cidrs : ["tcp|${c}", "udp|${c}"]])) : []
  }
}
