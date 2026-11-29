############################################################
# 02-s3
#   업무용 S3 버킷 (state 하나). 로그·관리용 버킷은 00-bootstrap
#   - s3-core : 버킷마다 보안 기본값(퍼블릭 차단, ACL 끔, 버전 관리, s3 CMK 암호화, HTTPS·TLS 1.2·암호화 강제 정책),
#               수명 주기, 접근 로그, 접근 정책 JSON(deployment/s3-core/src/s3-<키>.policy.json), 백업·CloudFront 태그
#   읽는 값: /iac/<site>/01-network/{base,endpoints}, /iac/_account/00-bootstrap/{kms,logs}, /iac/<site>/03-cdn/* (CloudFront, 있으면)
#   02-shared·02-efs와 같은 번호라 서로 읽지 않음 (병렬 가능)
#   결과는 /iac/<site>/02-s3/s3 에 남깁니다 (버킷 이름·ARN). CloudFront 단계는 태그 Use-cloudfront 또는 이 값으로 버킷을 찾음
############################################################

data "aws_ssm_parameter" "network" {
  for_each = toset(["base", "endpoints"])
  name     = "/iac/${var.site}/01-network/${each.key}"
}

data "aws_ssm_parameter" "bootstrap" {
  for_each = toset(["kms", "logs"])
  name     = "/iac/_account/00-bootstrap/${each.key}"
}

# CloudFront 단계가 남긴 값 (없으면 빈 값): /iac/<site>/03-cdn/cloudfront = { <버킷 키> = [배포 ARN …] }
data "aws_ssm_parameters_by_path" "cdn" {
  path = "/iac/${var.site}/03-cdn"
}

locals {
  network = { for k, p in data.aws_ssm_parameter.network : k => jsondecode(p.insecure_value) }
  boot    = { for k, p in data.aws_ssm_parameter.bootstrap : k => jsondecode(p.insecure_value) }

  # 기본 암호화 키: 중앙 키(central_kms_key_arns.s3)가 있으면 그것, 없으면 00-bootstrap s3 키
  s3_kms_key_arn = lookup(var.central_kms_key_arns, "s3", try(local.boot.kms.key_arns.s3, null))
  log_bucket     = try(local.boot.logs.bucket, null)

  # CloudFront 배포 ARN은 비밀값이 아님 (by_path 조회 결과는 민감값으로 표시되므로 풀어서 씀)
  cdn_values      = { for i, n in nonsensitive(data.aws_ssm_parameters_by_path.cdn.names) : n => nonsensitive(data.aws_ssm_parameters_by_path.cdn.values[i]) }
  cloudfront_arns = try(jsondecode(lookup(local.cdn_values, "/iac/${var.site}/03-cdn/cloudfront", "{}")), {})
}

module "bucket" {
  source   = "../deployment/s3-core"
  for_each = local.all_buckets # tfvars + src/buckets.csv

  network                      = local.network
  name                         = "s3-${each.key}"
  kms_key_arn                  = local.s3_kms_key_arn
  protect                      = local.protect.buckets
  backup                       = each.value.backup
  noncurrent_days              = each.value.noncurrent_days
  transition_days              = each.value.transition_days
  storage_class                = each.value.storage_class
  expiration_days              = each.value.expiration_days
  object_lock                  = each.value.object_lock
  cloudfront                   = each.value.cloudfront
  cloudfront_distribution_arns = try(local.cloudfront_arns[each.key], [])
  access_log                   = each.value.access_log
  vpce_only                    = each.value.vpce_only
  admin_role_arns              = var.admin_role_arns
  log_bucket                   = local.log_bucket
  common_tags                  = var.common_tags
}

locals {
  s3_all = { for k, m in module.bucket : k => m.bucket }
}

module "contract" {
  source = "../../aws-iac-terraform-module/module/management/aws-ssm-parameter-workload"
  count  = length(local.all_buckets) > 0 ? 1 : 0

  path_prefix = "/iac/${var.site}/02-s3"
  description = "02-s3 묶음 (버킷 이름·ARN)"
  parameters = {
    s3 = local.s3_all
  }

  common_tags = var.common_tags
  site        = var.site
  stack       = "02-s3"
  key_target  = "contract"
}

# 백업 플랜 확인 (경고만): backup = true인 버킷이 있는데 02-shared에 daily·pitr 플랜이 없으면 태그만 붙고 백업되지 않음
check "backup_plans" {
  data "aws_ssm_parameter" "shared" {
    name = "/iac/${var.site}/02-shared/shared"
  }
  assert {
    condition     = !anytrue([for k, v in local.all_buckets : v.backup]) || alltrue([for p in ["daily", "pitr"] : contains(keys(try(jsondecode(data.aws_ssm_parameter.shared.insecure_value).backup_tag_keys, {})), p)])
    error_message = "backup = true인 버킷이 있는데 02-shared에 daily 또는 pitr 백업 플랜이 없습니다 (또는 02-shared가 아직 없음). 태그만 붙고 백업되지 않을 수 있습니다."
  }
}
