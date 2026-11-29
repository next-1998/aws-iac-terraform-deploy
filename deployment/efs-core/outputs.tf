output "efs" {
  description = "접속 정보 (03-compute·04-eks가 마운트할 때 씀)"
  value = {
    id           = module.fs.id
    arn          = module.fs.arn
    dns_name     = module.fs.dns_name
    sg_id        = module.sg.securitygroup_id
    mount_ips    = module.mount_target.ip_addresses
    backup       = var.backup
    allowed_cidr = local.allowed_cidrs
  }
}

output "settings" {
  description = "주요 설정 (확인·테스트용)"
  value = {
    name             = "${local.np}-efs-${local.efs_key}-01"
    sg_name          = "${local.np}-sg-efs${local.efs_key}-01"
    transition_to_ia = var.ia_days == 0 ? null : (var.ia_days == 1 ? "AFTER_1_DAY" : "AFTER_${var.ia_days}_DAYS")
    backup_tags      = local.backup_tags
    mount_azs        = sort(keys(var.common.mount_subnet_ids))
    allowed_cidrs    = local.allowed_cidrs
  }
}
