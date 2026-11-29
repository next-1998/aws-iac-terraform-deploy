output "efs" {
  description = "EFS 접속 정보 (키 → { id, dns_name, sg_id, mount_ips })"
  value       = local.efs_all
}

output "efs_kms_key" {
  value = local.any_efs ? {
    arn    = module.efs_common[0].contract.kms_key_arn
    source = module.efs_common[0].contract.kms_key_source
  } : null
}

# 마운트 서브넷이 AZ마다 있는지 (태그 Use-efs 서브넷도 efs_subnet_cidrs도 없으면 막음)
output "efs_subnet_check" {
  value = local.any_efs ? module.efs_common[0].contract.mount_cidrs : null

  precondition {
    condition     = !local.any_efs || length(try(module.efs_common[0].missing_azs, [])) == 0
    error_message = "EFS 마운트 서브넷이 없는 AZ가 있습니다: ${join(", ", try(module.efs_common[0].missing_azs, []))}. 01-network purpose_subnets에 use = [\"efs\", …] 서브넷을 만들거나 efs_subnet_cidrs에 AZ마다 CIDR을 넣으세요."
  }
}

# EFS 위치 검사 (협의값 efs_placement와 실제 마운트 서브넷 대역). 다르면 원인과 고치는 방법을 보여 주고 plan에서 막음
output "efs_placement_check" {
  value = local.any_efs ? var.efs_placement : null

  precondition {
    condition     = !local.any_efs || length(try(module.efs_common[0].placement_issues, [])) == 0
    error_message = try(module.efs_common[0].placement_message, "")
  }
}

# 접근 허용이 비어 있으면 알림 (처음 구축 때 03-compute가 아직 없으면 정상. 03-compute 배포 뒤 02-efs를 다시 apply)
check "efs_access" {
  assert {
    condition     = !local.any_efs || alltrue([for k, m in module.efs : length(m.settings.allowed_cidrs) > 0])
    error_message = "접근 허용 대역이 없는 EFS가 있습니다 (태그 Access-efs 서브넷이 아직 없음). 03-compute를 배포한 뒤 02-efs를 다시 apply하거나 allowed_cidrs를 넣으세요."
  }
}
