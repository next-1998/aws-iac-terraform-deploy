############################################################
# EFS 키 (파일 시스템 암호화). central_kms_key_arns.efs가 있으면 중앙 키, 없으면 이 계정에 만듦
############################################################
locals {
  local_efs_key = !contains(keys(var.central_kms_key_arns), "efs")
}

module "kms_key" {
  source = "../../../aws-iac-terraform-module/module/security/aws-kms-workload/key"
  count  = local.local_efs_key ? 1 : 0

  key_name                = "${local.np}-kms-efs-01"
  description             = "${local.site} EFS encryption"
  enable_key_rotation     = true
  deletion_window_in_days = var.protect_kms_keys ? 30 : 7
  prevent_destroy         = var.protect_kms_keys

  key_administrators = var.kms_key_administrators

  common_tags   = var.common_tags
  resource_tags = local.resource_tags
  site          = local.site
  stack         = var.name
  key_target    = "efs"
}

module "kms_alias" {
  source = "../../../aws-iac-terraform-module/module/security/aws-kms-workload/alias"
  count  = local.local_efs_key ? 1 : 0

  name          = "${local.np}-kms-efs-01"
  target_key_id = module.kms_key[0].key_id
}

locals {
  efs_kms_key_arn = local.local_efs_key ? module.kms_key[0].key_arn : var.central_kms_key_arns["efs"]
}
