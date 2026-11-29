############################################################
# DB 위치 검사: 협의값(placement)과 실제 DB 서브넷 대역이 같은지
#   internal = 모든 DB 서브넷이 내부 대역(01-network internal_cidr, 100.64.0.0/16) 안
#   routable = 모든 DB 서브넷이 내부 대역 밖 (사내망에서 접근 가능한 대역)
#   위치는 태그 Use-db = true 서브넷(있으면) 또는 자기 서브넷(db_subnet_cidrs)으로 정해지므로, 태그를 잘못 달면 여기서 잡힘
############################################################
locals {
  internal_cidr = try(local.base.internal_cidr, null)

  # AZ(또는 수동 서브넷 이름) → CIDR, 서브넷 이름 (실제 DB가 쓰는 서브넷)
  placement_cidrs = merge({ for k, s in local.all_subnets : k => s.cidr }, module.subnet_use.subnet_cidrs)
  placement_names = merge(
    { for k, s in local.standard_subnets : k => "${local.np}-sbn-db-01-${local.base.az_short[s.az]}" },
    { for k, s in local.manual_subnets : k => "${local.np}-sbn-${k}-01" },
    module.subnet_use.subnet_names,
  )

  is_internal = {
    for k, c in local.placement_cidrs : k => local.internal_cidr != null && c != null && try(
      tonumber(split("/", c)[1]) >= tonumber(split("/", local.internal_cidr)[1]) &&
      cidrsubnet(format("%s/%s", cidrhost(c, 0), split("/", local.internal_cidr)[1]), 0, 0) == local.internal_cidr,
    false)
  }
  placement_wrong = [
    for k, c in local.placement_cidrs : "${k} ${c} (${lookup(local.placement_names, k, k)})"
    if c != null && (var.placement == "internal") != local.is_internal[k]
  ]
}

output "placement_issues" {
  description = "협의값(placement)과 대역이 다른 DB 서브넷 (없으면 빈 목록). 03-database가 plan에서 막음"
  value       = local.placement_wrong
}

output "placement_message" {
  description = "위치가 다를 때 보여 줄 설명 (원인·고치는 방법)"
  value = join("", [
    "DB 위치가 협의값과 다릅니다: db_placement = \"${var.placement}\"인데 DB 서브넷이 ",
    var.placement == "routable" ? "내부 대역(${coalesce(local.internal_cidr, "100.64.0.0/16")})" : "내부 대역 밖(routable)",
    "입니다 (${join(", ", local.placement_wrong)}",
    local.use_shared ? " — 태그 Use-db = true 서브넷이라 이 위치로 잡힘" : " — 03-database db_subnet_cidrs 또는 01-network 배치 규칙 값",
    "). 고치는 방법: ",
    local.use_shared ? (var.placement == "routable" ? "01-network purpose_subnets(또는 그 서브넷)의 use에서 db를 빼고 db_subnet_cidrs를 routable 대역으로 넣거나, " : "내부 대역 서브넷에 Use-db 태그를 달거나, ") : (var.placement == "routable" ? "db_subnet_cidrs를 routable 대역으로 바꾸거나, " : "01-network purpose_subnets에 내부 대역 서브넷을 만들고 use에 db를 넣거나, "),
    "협의값이 다르면 db_placement = \"${var.placement == "routable" ? "internal" : "routable"}\"로 바꾸세요.",
  ])
}
