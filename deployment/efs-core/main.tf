############################################################
# efs-core: EFS 파일 시스템 하나 (02-efs가 efs 항목마다 호출)
#   파일 시스템 <접두어>-efs-<키>-01 (암호화 항상, efs-common 키)
#   마운트 대상: AZ마다 하나 (efs-common이 정한 서브넷: 용도 태그 Use-efs 서브넷 또는 EFS 자기 서브넷)
#   SG <접두어>-sg-efs<키>-01: NFS 2049 ← 태그 Access-efs 서브넷 대역 + allowed_cidrs. 아웃바운드 없음
#     + 설계 때 정한 규칙 src/efs-<키>.sg_rules.csv (sg 열: efs, 형식은 module/_sg_rules_csv/README.md)
#   백업: backup = true → 태그 Backup-daily = true (02-shared AWS Backup이 태그로 선택. EFS는 시점 복구 없음)
############################################################
locals {
  network = var.common.network
  routing = var.common.network.routing
  base    = local.network.base
  site    = local.base.site
  np      = local.base.name_prefix
  key     = replace(var.name, "-", "_")
  efs_key = trimprefix(var.name, "efs-")

  allowed_cidrs = distinct(concat(var.common.access_cidrs, coalesce(var.allowed_cidrs, [])))
  resource_tags = local.base.resource_tags
  backup_tags   = var.backup ? { "Backup-daily" = "true" } : {}
}

module "sg" {
  source = "../../../aws-iac-terraform-module/module/security/aws-securitygroup-workload/security-group"

  name        = "${local.np}-sg-efs${local.efs_key}-01"
  description = "EFS ${local.efs_key} (NFS from Access-efs subnets and allowed_cidrs)"
  vpc_id      = local.base.vpc_id

  common_tags   = var.common_tags
  resource_tags = local.resource_tags
  site          = local.site
  stack         = var.name
  key_target    = local.key
}

module "fs" {
  source = "../../../aws-iac-terraform-module/module/storage/aws-efs-workload/file-system"

  name             = "${local.np}-efs-${local.efs_key}-01"
  kms_key_id       = var.common.kms_key_arn
  performance_mode = var.performance_mode
  throughput_mode  = var.throughput_mode
  transition_to_ia = var.ia_days == 0 ? null : (var.ia_days == 1 ? "AFTER_1_DAY" : "AFTER_${var.ia_days}_DAYS")

  common_tags   = var.common_tags
  resource_tags = merge(local.resource_tags, local.backup_tags)
  site          = local.site
  stack         = var.name
  key_target    = local.key
}

module "mount_target" {
  source = "../../../aws-iac-terraform-module/module/storage/aws-efs-workload/mount-target"

  file_system_id = module.fs.id
  mount_targets = {
    for az in local.base.azs : az => {
      subnet_id       = var.common.mount_subnet_ids[az]
      security_groups = concat([module.sg.securitygroup_id], local.access_sg_ids) # 서비스 SG + 접근자 SG
    } if contains(keys(var.common.mount_subnet_ids), az)
  }
}
