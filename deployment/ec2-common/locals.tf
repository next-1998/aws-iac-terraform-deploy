locals {
  base    = var.network.base
  subnets = var.network.subnets
  routing = var.network.routing

  site   = local.base.site
  prefix = "${local.site}-${var.name}"

  # 이름 규칙: <np>-<유형>-<이름>-<순번>[-<AZ>] (np = 00-bootstrap naming 접두어)
  np = local.base.name_prefix

  # ResourceKey 대상 (stack 이름의 '-'를 '_'로)
  key = replace(var.name, "-", "_")

  # 리소스 생성 시 붙이는 변경 태그
  resource_tags = local.base.resource_tags

  azs = local.base.azs

  ############################################################
  # 서브넷 (DB·EFS와 같은 규칙)
  #   용도 지정: 이 VPC에서 태그 Use-ec2 = true (Tier = private) 서브넷이 AZ마다 있으면 그것 (01-network purpose_subnets. 경로·Access 태그도 01-network)
  #   자기 서브넷 (태그 서브넷이 없을 때): 01-network 배치 규칙(v1) ec2 칸 → 없으면 내부 대역 고정 칸 (subnets.internal.ec2, AZ당 /24)
  #   둘 다 없으면 서브넷을 만들지 않고 contract 출력에서 막음. 자기 서브넷이 있는데 태그 서브넷이 생기면 태그 서브넷으로 옮김 (plan 경고)
  #   수동: 01-network manual_subnets 중 purpose = "ec2" (키 = 이름)
  ############################################################
  use_tagged = try(module.subnet_use[0].mode, "own") == "tagged"
  standard_subnets = local.use_tagged ? {} : {
    for az in local.azs : az => {
      az   = az
      cidr = try(local.subnets.cidrs.ec2[az], try(local.subnets.internal.ec2[az], null))
      key  = "${local.key}_${local.base.az_short[az]}"
    } if try(local.subnets.cidrs.ec2[az], try(local.subnets.internal.ec2[az], null)) != null
  }
  manual_subnets = {
    for name, s in local.subnets.manual : name => { az = s.az, cidr = s.cidr, key = "${local.key}_${replace(name, "-", "_")}" }
    if s.purpose == "ec2"
  }
  all_subnets = merge(local.standard_subnets, local.manual_subnets)
  # 이 단계가 만든 서브넷이 있는 AZ (라우트 테이블은 여기만. 태그 서브넷의 경로는 01-network)
  rt_azs = distinct([for k, s in local.all_subnets : s.az])
  # EC2가 쓸 서브넷 (AZ → ID): 태그 Use-ec2 서브넷 또는 자기 서브넷
  ec2_subnet_ids = local.use_tagged ? module.subnet_use[0].subnet_ids : { for az, s in local.standard_subnets : az => module.subnet[az].vpc_subnet[0].id }
  missing_azs    = [for az in local.azs : az if !contains(keys(local.ec2_subnet_ids), az)]

  # 사내망 경로 (EC2는 routable 대역 → TGW / peering 직접)
  corp_routes = local.routing.has_tgw && length(local.routing.corp_cidrs) > 0
}
