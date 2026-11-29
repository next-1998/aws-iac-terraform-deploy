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

output "eksadm" {
  value = var.eksadm.enabled ? {
    instance_id = module.ec2_eksadm[0].instance_id
    private_ip  = module.ec2_eksadm[0].private_ip
    tools       = module.ec2_eksadm[0].eks_tools.versions
  } : null
}

# 수행자 접근 여부 (필수 협의값): 켠 서버 용도마다 project_access를 정하지 않으면 plan에서 막음
output "project_access_check" {
  value = {
    was    = var.was.enabled ? var.was.project_access : null
    webide = var.webide.enabled ? var.webide.project_access : null
    eksadm = var.eksadm.enabled ? var.eksadm.project_access : null
  }

  precondition {
    condition     = length(local.project_access_missing) == 0
    error_message = "project_access를 정하지 않은 서버 용도가 있습니다: ${join(", ", local.project_access_missing)}. 프로젝트 수행자(project_adm, project_dev)가 이 서버에 SSH로 접근하는지 협의해 true 또는 false로 넣으세요."
  }
}

locals {
  project_access_missing = [for n, s in { was = var.was, webide = var.webide, eksadm = var.eksadm } : n if s.enabled && s.project_access == null]
}
