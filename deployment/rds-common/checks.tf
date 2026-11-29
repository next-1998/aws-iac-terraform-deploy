############################################################
# DB 위치 검사: 협의값(placement)과 실제 DB 서브넷 대역이 같은지
#   internal = 모든 DB 서브넷이 내부 대역(01-network internal_cidr, 100.64.0.0/16) 안
#   routable = 모든 DB 서브넷이 내부 대역 밖 (사내망에서 접근 가능한 대역)
#   위치는 태그 Use-db = true 서브넷(있으면) 또는 자기 서브넷(배치 규칙 DB 칸, 없으면 내부 대역 자동 칸)으로 정해지므로, 태그를 잘못 달면 여기서 잡힘
############################################################
locals {
  # 내부 대역은 항상 100.64.0.0/16 (01-network가 붙이지 않았어도 같은 기준으로 판단)
  internal_cidr = coalesce(try(local.base.internal_cidr, null), "100.64.0.0/16")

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
    local.use_shared ? " — 태그 Use-db = true 서브넷이라 이 위치로 잡힘" : " — 태그 Use-db 서브넷이 없어 자기 서브넷(배치 규칙 DB 칸 또는 내부 대역 자동 칸)으로 잡힘",
    "). 고치는 방법: ",
    local.use_shared ? (var.placement == "routable" ? "01-network에서 routable 대역 서브넷에 Use-db 태그를 달고 내부 대역 서브넷의 use에서 db를 빼거나, " : "01-network에서 내부 대역 서브넷에 Use-db 태그를 달거나 routable 서브넷의 use에서 db를 빼거나, ") : (var.placement == "routable" ? "01-network에서 routable 대역 서브넷에 Use-db 태그를 달거나(purpose_subnets), " : "01-network vpc_cidrs에 내부 대역(100.64.0.0/16 internal)을 추가하거나, "),
    "협의값이 다르면 db_placement = \"${var.placement == "routable" ? "internal" : "routable"}\"로 바꾸세요.",
  ])
}

# DB 서브넷이 AZ마다 있는지: 태그 Use-db 서브넷도, 자기 서브넷 칸(v1 DB 칸·내부 대역)도 없으면 03-database가 막음
locals {
  db_missing_azs = [for az in local.azs : az if !contains(keys(local.db_subnet_ids), az)]
  # 지금의 EKS 내부 배치(eks_placement = internal)는 내부 대역을 AZ별로 통째로 써서 내부 대역 자동 칸과 겹침
  db_eks_conflict = !local.use_shared && try(local.subnets.eks_placement, null) == "internal" && anytrue([for k, s in local.standard_subnets : can(cidrsubnet(s.cidr, 0, 0)) && startswith(s.cidr, "100.64.")])
}

output "subnet_issues" {
  description = "DB 서브넷 문제 (없으면 빈 목록). 03-database가 plan에서 막음"
  value = concat(
    length(local.db_missing_azs) > 0 ? ["DB 서브넷이 없는 AZ가 있습니다 (${join(", ", local.db_missing_azs)}): 태그 Use-db = true (Tier = private) 서브넷이 없고, VPC에 내부 대역(01-network vpc_cidrs의 100.64.0.0/16 internal)도 없습니다. 01-network에서 Use-db 태그 서브넷(purpose_subnets)을 만들거나 내부 대역을 추가하세요."] : [],
    local.db_eks_conflict ? ["01-network eks_placement = \"internal\"은 내부 대역 전체를 써서 DB 자동 서브넷(내부 대역 고정 칸)과 겹칩니다. Use-db 태그 서브넷을 쓰거나 eks_placement를 바꾸세요 (EKS는 이후 내부 대역 EKS 칸으로 옮길 예정)."] : [],
  )
}
