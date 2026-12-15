############################################################
# CloudTrail (계정 단위) → S3
#   추적 <접두어>-ct-main-01: 모든 리전, 전역 서비스 이벤트, 로그 파일 무결성 검증
#   S3 경로: <로그 버킷>/<VPC 이름>/cloudtrail/<추적 이름>/AWSLogs/<계정>/CloudTrail/<리전>/YYYY/MM/DD/
#   기본은 이 계정 로그 버킷. 로그를 중앙화하면 cloudtrail.bucket_name에 중앙 로그 버킷 이름
#     (중앙 버킷 정책에 이 계정 추적의 쓰기 허용 필요: 중앙 계정 사전 요청)
#   조직 추적(Control Tower 등)이 이 계정을 이미 기록하면 cloudtrail.enabled = false (이중 기록·비용 방지)
############################################################
variable "cloudtrail" {
  description = <<-EOT
    CloudTrail 추적 (로그는 항상 구성 원칙: 기본 켬)
      enabled     : false면 만들지 않음 (조직 추적이 이 계정을 기록할 때). 비우면 deploy_mode를 따름 (with_cicd면 끔)
      bucket_name : 로그를 받을 버킷 이름. null이면 이 계정 로그 버킷 (중앙화하면 중앙 로그 버킷)
  EOT
  type = object({
    enabled     = optional(bool) # 비우면 deploy_mode (with_cicd면 끔: cicd 00-bootstrap 추적이 이 계정을 기록)
    bucket_name = optional(string)
  })
  default = {}
}

locals {
  trail_name   = "${local.name_prefix}-ct-main-01"
  trail_arn    = "arn:${data.aws_partition.current.partition}:cloudtrail:${local.region}:${local.account_id}:trail/${local.trail_name}"
  trail_prefix = "${local.vpc_name}/cloudtrail/${local.trail_name}"
  # 이 계정 로그 버킷으로 보내는지 (그래야 이 단계가 버킷 정책에 CloudTrail 허용을 넣음)
  trail_local  = local.manage.cloudtrail && var.cloudtrail.bucket_name == null && var.create_log_bucket
  trail_bucket = var.cloudtrail.bucket_name != null ? var.cloudtrail.bucket_name : try(module.log_bucket["this"].id, null)

  # 로그 버킷 정책에 넣는 CloudTrail 허용 (이 추적만: aws:SourceArn)
  cloudtrail_bucket_statements = local.trail_local ? [
    {
      Sid       = "CloudTrailAclCheck"
      Effect    = "Allow"
      Principal = { Service = "cloudtrail.amazonaws.com" }
      Action    = "s3:GetBucketAcl"
      Resource  = "{bucket_arn}"
      Condition = { StringEquals = { "aws:SourceArn" = local.trail_arn } }
    },
    {
      Sid       = "CloudTrailWrite"
      Effect    = "Allow"
      Principal = { Service = "cloudtrail.amazonaws.com" }
      Action    = "s3:PutObject"
      Resource  = "{bucket_arn}/${local.trail_prefix}/AWSLogs/${local.account_id}/*"
      Condition = { StringEquals = { "s3:x-amz-acl" = "bucket-owner-full-control", "aws:SourceArn" = local.trail_arn } }
    },
  ] : []
}

module "cloudtrail" {
  source = "../../aws-iac-terraform-module/module/monitor_log/aws-cloudtrail-workload/trail"
  count  = local.manage.cloudtrail && (var.cloudtrail.bucket_name != null || var.create_log_bucket) ? 1 : 0 # 버킷이 없으면 만들지 않고 cloudtrail_check가 막음

  name = local.trail_name
  # 이 계정 버킷이면 버킷 정책(CloudTrail 허용)이 먼저 적용된 뒤 만듦 (정책 결과를 거쳐 버킷 이름을 넘겨 순서 보장)
  s3_bucket_name = local.trail_local ? (length(module.log_policy["this"].policy) > 0 ? local.trail_bucket : null) : local.trail_bucket
  s3_key_prefix  = local.trail_prefix

  common_tags = var.common_tags
  site        = local.tag.site
  stack       = local.tag.stack
  key_target  = "main"
}

output "cloudtrail_check" {
  description = "CloudTrail 추적 (이름, 버킷, 경로)"
  value       = local.manage.cloudtrail ? { name = local.trail_name, bucket = local.trail_bucket, prefix = local.trail_prefix } : null

  precondition {
    condition     = !local.manage.cloudtrail || var.cloudtrail.bucket_name != null || var.create_log_bucket
    error_message = "CloudTrail을 켰는데 로그를 받을 버킷이 없습니다: create_log_bucket = false면 cloudtrail.bucket_name(중앙 로그 버킷)을 넣거나, 조직 추적을 쓰면 cloudtrail.enabled = false로 하세요."
  }
}
