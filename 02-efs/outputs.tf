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

# 마운트 서브넷이 AZ마다 있는지 (태그 Use-efs 서브넷도 내부 대역도 없으면 막음), EKS 내부 배치와 겹치는지
output "efs_subnet_check" {
  value = local.any_efs ? module.efs_common[0].contract.mount_cidrs : null

  precondition {
    condition     = !local.any_efs || length(try(module.efs_common[0].missing_azs, [])) == 0
    error_message = "EFS 마운트 서브넷이 없는 AZ가 있습니다: ${join(", ", try(module.efs_common[0].missing_azs, []))}. 태그 Use-efs = true (Tier = private) 서브넷이 없고, VPC에 내부 대역(01-network vpc_cidrs의 100.64.0.0/16 internal)도 없습니다. 01-network에서 Use-efs 태그 서브넷(purpose_subnets)을 만들거나 내부 대역을 추가하세요."
  }
  precondition {
    condition     = !local.any_efs || !try(module.efs_common[0].eks_conflict, false)
    error_message = "01-network eks_placement = \"internal\"은 내부 대역 전체를 써서 EFS 자동 서브넷(내부 대역 고정 칸)과 겹칩니다. Use-efs 태그 서브넷을 쓰거나 eks_placement를 바꾸세요 (EKS는 이후 내부 대역 EKS 칸으로 옮길 예정)."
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

# 수행자 접근 여부 (필수 협의값): 항목마다 project_access를 정하지 않으면 plan에서 막음
output "project_access_check" {
  value = { for k, v in local.all_efs : k => v.project_access }

  precondition {
    condition     = alltrue([for k, v in local.all_efs : v.project_access != null])
    error_message = "project_access를 정하지 않은 EFS가 있습니다: ${join(", ", [for k, v in local.all_efs : k if v.project_access == null])}. 프로젝트 수행자(project_adm, project_dev)가 이 EFS에 접근하는지 협의해 true 또는 false로 넣으세요."
  }
}
