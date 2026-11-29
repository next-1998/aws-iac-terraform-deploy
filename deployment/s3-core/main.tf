############################################################
# s3-core: 업무용 S3 버킷 하나 (02-s3가 buckets 항목마다 호출). 로그·관리용 버킷은 00-bootstrap
#   이름 <접두어>-s3-<키>-01
#   보안 기본값 (코드에서 항상): 퍼블릭 접근 4개 차단, ACL 끔(BucketOwnerEnforced), 버전 관리, 기본 암호화(s3 CMK, 버킷 키),
#     정책: HTTPS만 / TLS 1.2 이상 / 다른 키·암호화 방식으로 올리기 거부
#   접근 정책: src/<name>.policy.json (버킷마다. 네트워크 제한·역할별 읽기·쓰기 등). 자리표시자는 아래 policy_vars
#   CloudFront: cloudfront = true → 태그 Use-cloudfront = true + OAC <접두어>-oac-<키>-01 (배포는 CloudFront 단계).
#               CloudFront 단계가 남긴 배포 ARN이 있으면 그 배포만 읽기 허용 문장 추가
#   백업: backup = true → 태그 Backup-daily, Backup-pitr (02-shared AWS Backup이 선택. 버전 관리 필요)
#   접근 로그: 00-bootstrap 로그 버킷 <VPC 이름>/s3/<버킷 이름>/
############################################################
locals {
  network    = var.network
  base       = local.network.base
  site       = local.base.site
  np         = local.base.name_prefix
  key        = replace(var.name, "-", "_")
  bucket_key = trimprefix(var.name, "s3-")
  name       = "${local.np}-s3-${local.bucket_key}-01"

  resource_tags = merge(
    local.base.resource_tags,
    var.backup ? { "Backup-daily" = "true", "Backup-pitr" = "true" } : {},
    var.cloudfront ? { "Use-cloudfront" = "true" } : {},
  )
}

module "bucket" {
  source = "../../../aws-iac-terraform-module/module/storage/aws-s3-workload/bucket"

  name                = local.name
  prevent_destroy     = var.protect
  force_destroy       = !var.protect # 테스트: 객체·버전까지 지우고 삭제 / 보호(운영): 삭제 불가
  object_lock_enabled = var.object_lock != null

  common_tags   = var.common_tags
  resource_tags = local.resource_tags
  site          = local.site
  stack         = var.name
  key_target    = local.key
}

module "public_access_block" {
  source = "../../../aws-iac-terraform-module/module/storage/aws-s3-workload/public-access-block"
  bucket = module.bucket.id
}

module "ownership" {
  source           = "../../../aws-iac-terraform-module/module/storage/aws-s3-workload/ownership"
  bucket           = module.bucket.id
  object_ownership = "BucketOwnerEnforced" # ACL 끔 (권한은 정책으로만)
}

module "versioning" {
  source = "../../../aws-iac-terraform-module/module/storage/aws-s3-workload/versioning"
  bucket = module.bucket.id
  status = "Enabled" # AWS Backup·객체 잠금에 필요. 항상 켬
}

module "encryption" {
  source      = "../../../aws-iac-terraform-module/module/storage/aws-s3-workload/encryption"
  bucket      = module.bucket.id
  kms_key_arn = var.kms_key_arn
}

module "lifecycle" {
  source = "../../../aws-iac-terraform-module/module/storage/aws-s3-workload/lifecycle"
  bucket = module.versioning.bucket

  lifecycle_rules = [{
    id                   = "default"
    transitions          = var.transition_days == null ? [] : [{ days = var.transition_days, storage_class = var.storage_class }]
    expiration_days      = var.expiration_days
    noncurrent_days      = var.noncurrent_days
    abort_multipart_days = 7
  }]
}

module "object_lock" {
  source = "../../../aws-iac-terraform-module/module/storage/aws-s3-workload/object-lock"
  count  = var.object_lock == null ? 0 : 1

  bucket = module.versioning.bucket
  mode   = var.object_lock.mode
  days   = var.object_lock.days
}

module "logging" {
  source = "../../../aws-iac-terraform-module/module/storage/aws-s3-workload/logging"
  count  = var.access_log && var.log_bucket != null ? 1 : 0

  bucket        = module.bucket.id
  target_bucket = var.log_bucket
  target_prefix = "${local.base.vpc_name}/s3/${local.name}/"
}

# CloudFront OAC (cloudfront = true일 때): 배포는 CloudFront 단계가 이 OAC ID(02-s3 결과 oac_id)로 만듦
module "oac" {
  source = "../../../aws-iac-terraform-module/module/network/aws-cloudfront-workload/origin-access-control"
  count  = var.cloudfront ? 1 : 0

  name        = "${local.np}-oac-${local.bucket_key}-01"
  description = "${local.name} (S3 origin)"
}
