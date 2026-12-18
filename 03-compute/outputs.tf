output "servers" {
  description = "용도 → 서버 (no → 이름, ID, IP, AZ)"
  value       = { for p, m in module.ec2_app : p => { for k, s in m.servers : k => { name = s.name, id = s.id, private_ip = s.private_ip, az = s.az } } }
}

output "albs" {
  description = "ALB가 있는 용도 → DNS 이름, 도메인 이름"
  value       = { for p, m in module.ec2_app : p => { dns_name = m.alb.dns_name, record_name = m.alb.record_name } if m.alb != null }
}

output "subnets" {
  description = "용도 → 서버 서브넷 출처 (purpose = 태그 Use-ec2-<용도>, common = ec2-common)"
  value       = { for p, m in module.ec2_app : p => m.subnet.source }
}

output "certificate_arn" {
  value = local.shared.certificate_arn
}

output "backup_plan_check" {
  description = "servers backup_plan이 02-shared에 실제로 있는 플랜인지 (없는 이름이면 태그만 붙고 백업되지 않으므로 plan에서 막음)"
  value       = local.backup_plans_unknown

  precondition {
    condition     = length(local.backup_plans_unknown) == 0
    error_message = "02-shared에 없는 백업 플랜입니다: ${join(", ", local.backup_plans_unknown)}. 사용할 수 있는 플랜: ${length(local.backup_plans_known) == 0 ? "(없음: 02-shared enable_backup = false)" : join(", ", local.backup_plans_known)}"
  }
}

# EBS 자동 증설: 디스크에 자동 증설 상한이 있으면 02-shared 증설 Lambda가 켜져 있어야 함 (알람이 호출할 대상)
output "ebs_grow_check" {
  description = "02-shared EBS 자동 증설 Lambda (켜졌는지, ARN)"
  value       = { enabled = local.ebs_grow.enabled, lambda_arn = try(local.ebs_grow.lambda_arn, null), used = local.ebs_auto_grow }

  precondition {
    condition     = !local.ebs_auto_grow || (local.ebs_grow.enabled && try(local.ebs_grow.lambda_arn, null) != null)
    error_message = "서버 디스크에 자동 증설(root_auto_grow_max·auto_grow_max)이 있는데 02-shared EBS 자동 증설 Lambda가 꺼져 있습니다. 02-shared ebs_auto_grow.enabled = true로 apply한 뒤 다시 plan하세요."
  }
}

# 경고만: 주말 중지 대상 서버가 있는데 02-shared 주말 중지 Lambda가 꺼져 있으면 태그만 붙고 중지되지 않음
check "weekend_stop" {
  assert {
    condition     = !local.weekend_stop_any || local.weekend_stop_on
    error_message = "weekend_stop = true인 서버가 있지만 02-shared ec2_weekend_stop.enabled = false입니다. 태그만 붙고 중지되지 않습니다."
  }
}
