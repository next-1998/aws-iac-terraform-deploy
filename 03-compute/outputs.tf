output "was" {
  value = var.was.enabled ? {
    instance_id  = module.ec2_was[0].instance_id
    private_ip   = module.ec2_was[0].private_ip
    alb_dns_name = module.ec2_was[0].alb_dns_name
  } : null
}

output "webide" {
  value = var.webide.enabled ? {
    instance_id  = module.ec2_webide[0].instance_id
    private_ip   = module.ec2_webide[0].private_ip
    alb_dns_name = module.ec2_webide[0].alb_dns_name
  } : null
}

output "certificate_arn" {
  value = local.shared.certificate_arn
}

output "backup_plan_check" {
  description = "backup_plans 입력이 02-shared에 실제로 있는 플랜인지 (없는 이름이면 태그만 붙고 백업되지 않으므로 plan에서 막음)"
  value       = local.backup_plans_unknown

  precondition {
    condition     = length(local.backup_plans_unknown) == 0
    error_message = "02-shared에 없는 백업 플랜입니다: ${join(", ", local.backup_plans_unknown)}. 사용할 수 있는 플랜: ${length(local.backup_plans_known) == 0 ? "(없음: 02-shared enable_backup = false)" : join(", ", local.backup_plans_known)}"
  }
}

# 수행자 접근 여부 (필수 협의값): 켠 서버 용도마다 project_access를 정하지 않으면 plan에서 막음
output "project_access_check" {
  value = {
    was    = var.was.enabled ? var.was.project_access : null
    webide = var.webide.enabled ? var.webide.project_access : null
  }

  precondition {
    condition     = length(local.project_access_missing) == 0
    error_message = "project_access를 정하지 않은 서버 용도가 있습니다: ${join(", ", local.project_access_missing)}. 프로젝트 수행자(project_adm, project_dev)가 이 서버에 SSH로 접근하는지 협의해 true 또는 false로 넣으세요."
  }
}

locals {
  project_access_missing = [for n, s in { was = var.was, webide = var.webide } : n if s.enabled && s.project_access == null]
}

# EBS 자동 증설: 서버 볼륨에 auto_grow가 있으면 02-shared 증설 Lambda가 켜져 있어야 함 (알람이 호출할 대상)
output "ebs_grow_check" {
  description = "02-shared EBS 자동 증설 Lambda (켜졌는지, ARN)"
  value       = { enabled = local.ebs_grow.enabled, lambda_arn = try(local.ebs_grow.lambda_arn, null), used = local.ebs_auto_grow }

  precondition {
    condition     = !local.ebs_auto_grow || (local.ebs_grow.enabled && try(local.ebs_grow.lambda_arn, null) != null)
    error_message = "서버 볼륨에 auto_grow가 있는데 02-shared EBS 자동 증설 Lambda가 꺼져 있습니다. 02-shared ebs_auto_grow.enabled = true로 apply한 뒤 다시 plan하세요."
  }
}

# 경고만: 주말 중지 대상 서버가 있는데 02-shared 주말 중지 Lambda가 꺼져 있으면 태그만 붙고 중지되지 않음
check "weekend_stop" {
  assert {
    condition     = !local.weekend_stop_any || local.weekend_stop_on
    error_message = "weekend_stop_enable = true인 서버가 있지만 02-shared ec2_weekend_stop.enabled = false입니다. 태그만 붙고 중지되지 않습니다."
  }
}
