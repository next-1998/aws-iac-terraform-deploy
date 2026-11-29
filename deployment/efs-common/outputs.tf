############################################################
# 위치 검사 값 (02-efs 루트가 plan에서 막음) + efs-core가 받는 값
############################################################
locals {
  internal_cidr = coalesce(try(local.base.internal_cidr, null), "100.64.0.0/16") # 내부 대역은 항상 100.64.0.0/16
  is_internal = {
    for az, c in local.mount_cidrs : az => local.internal_cidr != null && c != null && try(
      tonumber(split("/", c)[1]) >= tonumber(split("/", local.internal_cidr)[1]) &&
      cidrsubnet(format("%s/%s", cidrhost(c, 0), split("/", local.internal_cidr)[1]), 0, 0) == local.internal_cidr,
    false)
  }
  placement_wrong = [
    for az, c in local.mount_cidrs : "${az} ${c} (${lookup(local.mount_names, az, az)})"
    if c != null && (var.placement == "internal") != local.is_internal[az]
  ]
  # 마운트할 서브넷이 AZ마다 있는지 (태그 서브넷도 없고 내부 대역도 없으면 비어 있음)
  missing_azs = [for az in local.azs : az if !contains(keys(local.mount_subnet_ids), az)]
  # 지금의 EKS 내부 배치(eks_placement = internal)는 내부 대역을 AZ별로 통째로 써서 내부 대역 자동 칸과 겹침
  eks_conflict = !local.use_tagged && length(local.own_subnets) > 0 && try(local.subnets.eks_placement, null) == "internal"
}

output "contract" {
  description = "efs-core가 받는 값"
  value = {
    network     = var.network
    kms_key_arn = local.efs_kms_key_arn
    # 접근자 목록 (01-network access_lists) → SG 기본 규칙. 운영 모드면 operation = false 목록은 뺌
    access_lists     = { for n, a in try(var.network.routing.access_lists, {}) : n => { id = a.id, max_entries = a.max_entries, project = !a.operation } if a.operation || !var.operation } # project = 수행자 목록 (리소스의 project_access가 true일 때만 붙임)
    kms_key_source   = local.local_efs_key ? "local" : "central"
    mount_subnet_ids = local.mount_subnet_ids # AZ → 서브넷 ID
    mount_cidrs      = local.mount_cidrs
    use_tagged       = local.use_tagged # 태그 Use-efs 서브넷을 쓰는지
    # 기본 접근 허용: 태그 Access-efs = true 서브넷 대역 (EC2 등)
    access_cidrs = sort(distinct([for id, s in data.aws_subnet.access_efs : s.cidr_block]))
  }
}

output "missing_azs" {
  description = "마운트할 서브넷이 없는 AZ (있으면 02-efs가 plan에서 막음)"
  value       = local.missing_azs
}

output "placement_issues" {
  description = "협의값(placement)과 대역이 다른 마운트 서브넷 (없으면 빈 목록)"
  value       = local.placement_wrong
}

output "placement_message" {
  description = "위치가 다를 때 보여 줄 설명 (원인·고치는 방법)"
  value = join("", [
    "EFS 위치가 협의값과 다릅니다: efs_placement = \"${var.placement}\"인데 마운트 서브넷이 ",
    var.placement == "routable" ? "내부 대역(${coalesce(local.internal_cidr, "100.64.0.0/16")})" : "내부 대역 밖(routable)",
    "입니다 (${join(", ", local.placement_wrong)}",
    local.use_tagged ? " — 태그 Use-efs = true 서브넷이라 이 위치로 잡힘" : " — 태그 Use-efs 서브넷이 없어 내부 대역 자동 칸으로 잡힘",
    "). 고치는 방법: ",
    local.use_tagged ? (var.placement == "routable" ? "01-network에서 routable 대역 서브넷에 Use-efs 태그를 달고 내부 대역 서브넷의 use에서 efs를 빼거나, " : "01-network에서 내부 대역 서브넷에 Use-efs 태그를 달거나 routable 서브넷의 use에서 efs를 빼거나, ") : (var.placement == "routable" ? "01-network에서 routable 대역 서브넷에 Use-efs 태그를 달거나(purpose_subnets), " : "01-network vpc_cidrs에 내부 대역(100.64.0.0/16 internal)을 추가하거나, "),
    "협의값이 다르면 efs_placement = \"${var.placement == "routable" ? "internal" : "routable"}\"로 바꾸세요.",
  ])
}

output "eks_conflict" {
  description = "EKS 내부 배치(eks_placement = internal)와 내부 대역 자동 칸이 겹치는지 (겹치면 02-efs가 막음)"
  value       = local.eks_conflict
}
