locals {
  base    = var.network.base
  subnets = var.network.subnets
  routing = var.network.routing

  site   = local.base.site
  prefix = "${local.site}-${var.name}"
  np     = local.base.name_prefix # 이름 접두어 (00-bootstrap naming)

  # ResourceKey 대상 (stack 이름의 '-'를 '_'로)
  key = replace(var.name, "-", "_")

  resource_tags = local.base.resource_tags
  azs           = local.base.azs

  ############################################################
  # DB 서브넷
  #   용도 지정: 이 VPC에서 태그 Use-db = true 서브넷 (plan 때 조회, subnet_use 모듈). 사용 AZ마다 있으면 자기 서브넷을 만들지 않고 그 서브넷을 씀
  #         자기 DB 서브넷이 있는데 태그 서브넷이 생기면 태그 서브넷으로 옮김 (plan 경고)
  #   자기 서브넷 (태그 서브넷이 없을 때): 01-network 배치 규칙(v1) DB 칸 → 없으면 내부 대역 고정 칸 (01-network subnets.internal.db)
  #   둘 다 없으면 서브넷을 만들지 않고 03-database가 plan에서 막음 (태그 서브넷을 만들거나 01-network vpc_cidrs에 내부 대역 추가)
  #   수동: 01-network manual_subnets 중 purpose = "db" (키 = 이름)
  ############################################################
  shared_db  = module.subnet_use.subnet_ids
  use_shared = module.subnet_use.mode == "tagged"

  standard_subnets = local.use_shared ? {} : {
    for az in local.azs : az => {
      az   = az
      cidr = try(local.subnets.cidrs.db[az], try(local.subnets.internal.db[az], null))
      key  = "${local.key}_${local.base.az_short[az]}"
    } if try(local.subnets.cidrs.db[az], try(local.subnets.internal.db[az], null)) != null
  }
  manual_subnets = {
    for name, s in local.subnets.manual : name => { az = s.az, cidr = s.cidr, key = "${local.key}_${replace(name, "-", "_")}" }
    if s.purpose == "db"
  }
  all_subnets = merge(local.standard_subnets, local.manual_subnets)
  # 이 단계가 만든 서브넷이 있는 AZ (라우트 테이블은 여기만. 용도 지정 서브넷 라우팅은 01-network가 함)
  rt_azs = distinct([for k, s in local.all_subnets : s.az])
  # DB가 쓸 서브넷 (AZ → ID): 용도 태그(Use-db) 서브넷 또는 자기 서브넷
  db_subnet_ids = local.use_shared ? local.shared_db : { for az, s in local.standard_subnets : az => module.subnet[az].vpc_subnet[0].id }

  # 사내망 경로: DB 관리 도구 등 사내망에서 접속할 때 돌아가는 경로 (TGW)
  corp_routes = local.routing.has_tgw && length(local.routing.corp_cidrs) > 0

  # AZ의 DB 서브넷이 모두 내부 대역(100.64.0.0/16)이면 사내망·peering 대역은 같은 AZ private NAT로 (100.64는 사내망에서 돌아올 수 없음)
  #   routable 대역이면 사내망 → TGW, peering → peering (기존)
  rt_internal = { for az in local.rt_azs : az => alltrue([for k, s in local.all_subnets : tonumber(split("/", s.cidr)[1]) >= 16 && cidrsubnet(format("%s/16", cidrhost(s.cidr, 0)), 0, 0) == "100.64.0.0/16" if s.az == az]) }
  via_nat     = { for az, i in local.rt_internal : az => i && local.routing.has_private_nat }
}
