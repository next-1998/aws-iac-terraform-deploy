############################################################
# contract: 다음 단계(02-shared, 03-*, 04-eks)가 받는 값
#   01-network 단계 루트가 묶음(bundle)별로 Parameter Store에 씁니다.
#     /iac/<site>/01-network/base, subnets, routing, endpoints, dns
#   규칙: 기존 키의 이름을 바꾸거나 지우지 않습니다 (다음 단계가 깨짐). 추가만 합니다.
############################################################
locals {
  contract = {
    base = {
      contract_version = 1
      site             = var.site
      layout_version   = var.layout_version
      subnet_mode      = local.manual_mode ? "manual" : "layout" # manual = subnet_cidrs 직접 입력
      vpc_id           = module.vpc.vpc.id
      vpc_name         = var.vpc_name
      name_prefix      = var.name_prefix # 이름 앞부분 (다음 단계가 <name_prefix>-<유형>-<이름>-<순번>[-<AZ>]로 씀)
      azs              = local.azs
      az_short         = local.az_short
      vpc_cidrs        = local.vpc_cidrs
      primary_cidr     = local.primary_cidr
      extra_routable   = local.extra_routable
      internal_cidr    = local.internal_cidr
      enable_public    = var.enable_public
      resource_tags    = local.resource_tags
    }

    subnets = {
      # network-base가 만든 서브넷 ID (용도 → AZ → ID)
      ids = local.subnet_ids
      # 모든 용도의 CIDR (용도 → AZ → CIDR). ec2, db는 <유형>-common이 이 값으로 서브넷을 만듦
      cidrs = local.subnet_cidrs
      # (사용 안 함) 예전 EKS 배치 값. 다음 단계가 깨지지 않게 키만 남김. EKS 서브넷은 04-eks가 정함 (태그 Use-eks-<노드그룹> → 내부 대역 EKS 칸)
      eks_placement = null
      eks_cidrs     = {}
      # 내부 대역 고정 배치 (내부 대역을 쓸 때만): 용도 그룹 → AZ → CIDR, 데이터 종류(db·efs·cache) → AZ → CIDR
      internal_groups = local.internal_group_cidrs
      internal        = local.internal_subnet_cidrs
      # 수동 서브넷 (purpose별). 해당 <유형>-common이 생성
      manual = { for s in var.manual_subnets : s.name => s }
      # 용도 지정 서브넷 (purpose_subnets): 이름 → { use, AZ → CIDR·ID }, 종류 → AZ → 서브넷 ID·CIDR (그 종류를 받는 용도 지정 서브넷)
      purpose           = { for n, s in var.purpose_subnets : n => { use = s.use, cidrs = { for az in local.azs : az => s.cidrs[local.az_short[az]] if contains(keys(s.cidrs), local.az_short[az]) }, ids = lookup(local.subnet_ids, n, {}) } }
      purpose_for       = local.purpose_for
      purpose_cidrs_for = local.purpose_cidrs_for
    }

    routing = {
      has_public      = var.enable_public
      has_tgw         = local.use_tgw
      has_private_nat = local.create_private_nat
      igw_id          = var.enable_public ? module.igw[0].vpc_igw.id : null
      public_nat_ids  = local.public_nat_ids  # AZ → 그 AZ가 쓸 public NAT
      private_nat_ids = local.private_nat_ids # AZ → 그 AZ가 쓸 private NAT
      nat_public_ips  = [for k, e in module.nat_eip : e.vpc_eip.public_ip]
      tgw_id          = var.tgw_id
      corp_cidrs      = var.corp_cidrs
      peerings        = var.peerings
      prefix_list_ids = module.prefix_list.ids
      # SG 규칙 한도 계산용 (prefix list를 참조하는 규칙 하나가 max_entries만큼 한도를 씀)
      prefix_list_max_entries = { for k, v in local.prefix_lists : k => v.max_entries }
      # 접근자 목록 (DB·EFS·캐시 SG 기본 규칙): 이름 → { id, max_entries, operation(운영 모드에서도 유지) }
      access_lists = { for n, a in var.access_lists : n => { id = module.prefix_list.ids[n], max_entries = a.max_entries, operation = a.operation } }
    }

    endpoints = {
      ids        = local.endpoint_ids                                                            # 서비스 → endpoint ID
      gateway    = { for s in var.gateway_endpoints : s => lookup(local.endpoint_ids, s, null) } # 라우트 테이블 연결 대상
      interface  = var.interface_endpoints
      vpce_sg_id = length(var.interface_endpoints) > 0 ? module.vpce_sg[0].securitygroup_id : null
      # vpce 서브넷 용량 (AZ마다 IP 수)과 다른 단계 몫 예약. 03-opensearch가 자리 검사에 씀
      vpce_capacity     = local.vpce_capacity
      vpce_reserved_ips = var.vpce_reserved_ips
    }

    dns = {
      zone_name       = local.zone_name
      private_zone_id = local.zone_name != null ? module.private_zone[0].route53_zone_zone_id[local.zone_name] : null
      public_zone_id  = local.create_public ? module.public_zone[0].route53_zone_zone_id[local.zone_name] : null
      parent_zone_id  = local.create_public ? data.aws_route53_zone.parent[0].zone_id : null # public 존을 만들 때만 (인증서 검증용 상위 존은 shared-common이 찾음)
      # Resolver inbound (resolver_inbound): VPC 밖에서 이 VPC 이름(EKS 비공개 API 주소, 비공개 존)을 조회할 IP. 꺼져 있으면 []
      resolver_inbound_ips = local.rslv_in_ready ? module.rslv_in[0].ip_addresses : []
    }
  }
}

output "contract" {
  description = "다음 단계로 넘길 값 (묶음별)"
  value       = local.contract
}

############################################################
# sizing: 설계서용 대역 정보 (리소스를 만들기 전에 plan으로 확인 가능)
############################################################
output "sizing" {
  description = "AZ별 대역 배치, 사용 가능 IP, 예비 공간"
  value = {
    layout_version    = var.layout_version
    primary_cidr      = local.primary_cidr
    azs               = local.azs
    az_block_prefix   = "/${local.az_block_prefix}"
    az_growth_reserve = local.az_growth_reserve
    per_az = {
      for az in local.azs : az => {
        az_block = lookup(local.az_block, az, null) # 직접 입력(subnet_cidrs)이면 null
        subnets = merge(
          {
            for name, m in local.subnet_cidrs : name => {
              cidr   = lookup(m, az, null)
              usable = contains(keys(m), az) ? local.usable[split("/", m[az])[1]] : null
              owner  = local.purpose_owner[name]
              active = name != "public" || var.enable_public
            }
          },
        )
        spare = lookup(local.spare_cidrs, az, [])
      }
    }
  }
}

output "default_security_group" {
  description = "잠근 기본 SG (규칙 없음)"
  value       = module.default_sg.default_security_group
}

output "prefix_list_entries" {
  description = "prefix list 이름 → 항목 (CIDR → 설명). 접근자 목록은 처음에 빈 값 (확인·테스트용)"
  value       = { for k, v in local.prefix_lists : k => v.entries }
}
