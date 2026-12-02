############################################################
# OpenSearch 키 (컬렉션 저장 데이터 암호화). central_kms_key_arns.opensearch가 있으면 중앙 키, 없으면 이 계정에 만듦
#   컬렉션을 만든 뒤에는 키를 바꿀 수 없음 (바꾸면 컬렉션을 새로 만들어야 함)
############################################################
locals {
  local_os_key = !contains(keys(var.central_kms_key_arns), "opensearch")
}

module "kms_key" {
  source = "../../../aws-iac-terraform-module/module/security/aws-kms-workload/key"
  count  = local.local_os_key ? 1 : 0

  key_name                = "${local.np}-kms-opensearch-01"
  description             = "${local.site} OpenSearch Serverless encryption"
  enable_key_rotation     = true
  deletion_window_in_days = var.protect_kms_keys ? 30 : 7
  prevent_destroy         = var.protect_kms_keys

  key_administrators = var.kms_key_administrators

  common_tags   = var.common_tags
  resource_tags = local.resource_tags
  site          = local.site
  stack         = var.name
  key_target    = "opensearch"
}

module "kms_alias" {
  source = "../../../aws-iac-terraform-module/module/security/aws-kms-workload/alias"
  count  = local.local_os_key ? 1 : 0

  name          = "${local.np}-kms-opensearch-01"
  target_key_id = module.kms_key[0].key_id
}

locals {
  os_kms_key_arn = local.local_os_key ? module.kms_key[0].key_arn : var.central_kms_key_arns["opensearch"]
}
