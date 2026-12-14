############################################################
# 버킷 정책 = 보안 기본 문장(코드, 항상) + CloudFront 허용(배포가 있을 때) + 접근 정책 JSON(src/<name>.policy.json)
#   policy 모듈이 항상 넣는 것: HTTPS만 허용(DenyInsecureTransport), TLS 1.2 미만 거부(DenyOldTls)
#   여기서 항상 넣는 것: 다른 KMS 키나 다른 암호화 방식으로 올리기 거부 (헤더를 안 주면 버킷 기본 암호화 = s3 CMK)
#   접근 정책 JSON: { "Statement": [ ... ] } 또는 [ ... ] (IAM 정책 문법 그대로). 자리표시자는 policy_vars
#     예: VPC 엔드포인트로 온 요청만 허용, 역할별 읽기·쓰기, 프로젝트 수행자 역할. 예제 src/policy.example.json
#   파일이 없으면 접근 정책 없음 (같은 계정 IAM 권한으로만 접근)
############################################################
data "aws_caller_identity" "current" {}
data "aws_region" "current" {}
data "aws_partition" "current" {}

# 지금 Terraform을 실행하는 역할 (세션 ARN → 역할 ARN). 차단 예외에 자동으로 넣음
data "aws_iam_session_context" "current" {
  arn = data.aws_caller_identity.current.arn
}

locals {
  # 차단 예외 역할: Terraform 실행 역할 + AWS Backup 역할(02-shared, 이름 규칙) + 사이트 관리 역할(admin_role_arns)
  #   AWS Backup은 서비스 주체가 아니라 백업 역할로 S3를 호출하므로 aws:PrincipalIsAWSService 예외에 걸리지 않음 → 역할로 예외
  exempt_role_arns = distinct(compact(concat(
    [data.aws_iam_session_context.current.issuer_arn],
    ["arn:${data.aws_partition.current.partition}:iam::${data.aws_caller_identity.current.account_id}:role/${local.np}-role-backup-01"],
    var.admin_role_arns,
  )))

  # 접근 정책 JSON 안에서 쓰는 자리표시자 → 실제 값
  policy_vars = {
    "{bucket}"       = local.name
    "{bucket_arn}"   = module.bucket.arn
    "{account_id}"   = data.aws_caller_identity.current.account_id
    "{region}"       = data.aws_region.current.region
    "{partition}"    = data.aws_partition.current.partition
    "{vpc_id}"       = local.base.vpc_id
    "{vpce_s3}"      = try(local.network.endpoints.gateway.s3, "") # 01-network S3 gateway endpoint ID
    "{kms_key_arn}"  = var.kms_key_arn
    "{exempt_roles}" = jsonencode(local.exempt_role_arns) # JSON 배열 그대로 (예: "aws:PrincipalArn": {exempt_roles})
  }

  policy_file = "${path.module}/src/${var.name}.policy.json"
  policy_raw  = var.policy_json != null ? var.policy_json : (fileexists(local.policy_file) ? file(local.policy_file) : "")
  # 자리표시자를 순서대로 바꿈 (값에 다른 자리표시자가 들어가지 않으므로 순서는 상관없음)
  policy_text = local.policy_raw == "" ? "" : replace(replace(replace(replace(replace(replace(replace(replace(replace(local.policy_raw,
    "{bucket_arn}", local.policy_vars["{bucket_arn}"]),
    "{bucket}", local.policy_vars["{bucket}"]),
    "{account_id}", local.policy_vars["{account_id}"]),
    "{region}", local.policy_vars["{region}"]),
    "{partition}", local.policy_vars["{partition}"]),
    "{vpc_id}", local.policy_vars["{vpc_id}"]),
    "{vpce_s3}", local.policy_vars["{vpce_s3}"]),
    "{kms_key_arn}", local.policy_vars["{kms_key_arn}"]),
  "{exempt_roles}", local.policy_vars["{exempt_roles}"])
  policy_ok = local.policy_text == "" || can(jsondecode(local.policy_text))
  # 파일이 없거나 잘못되면 빈 목록 (잘못된 JSON은 policy_check가 막음). { "Statement": [...] }와 [...] 둘 다 받음
  policy_decoded  = jsondecode(local.policy_ok && local.policy_text != "" ? local.policy_text : "[]")
  json_statements = flatten([try(local.policy_decoded.Statement, local.policy_decoded)])

  baseline_statements = [
    {
      Sid       = "DenyWrongKmsKey"
      Effect    = "Deny"
      Principal = "*"
      Action    = "s3:PutObject"
      Resource  = "{bucket_arn}/*"
      # 헤더를 준 요청만 검사 (헤더가 없으면 버킷 기본 암호화 = s3 CMK). IfExists는 헤더가 없을 때도 거부하므로 쓰지 않음
      Condition = { StringNotEquals = { "s3:x-amz-server-side-encryption-aws-kms-key-id" = var.kms_key_arn }, Null = { "s3:x-amz-server-side-encryption-aws-kms-key-id" = "false" } }
    },
    {
      Sid       = "DenyOtherEncryption"
      Effect    = "Deny"
      Principal = "*"
      Action    = "s3:PutObject"
      Resource  = "{bucket_arn}/*"
      Condition = { StringNotEquals = { "s3:x-amz-server-side-encryption" = "aws:kms" }, Null = { "s3:x-amz-server-side-encryption" = "false" } }
    },
    {
      # aws:kms만 주고 키 ID를 빼면 S3는 버킷 기본 키가 아니라 AWS 관리형 키(aws/s3)를 씀 → 거부
      #   암호화 헤더를 아예 안 주는 요청은 허용 (버킷 기본 암호화 = 지정 CMK)
      Sid       = "DenyKmsWithoutKeyId"
      Effect    = "Deny"
      Principal = "*"
      Action    = "s3:PutObject"
      Resource  = "{bucket_arn}/*"
      Condition = { Null = { "s3:x-amz-server-side-encryption" = "false", "s3:x-amz-server-side-encryption-aws-kms-key-id" = "true" } }
    },
  ]

  # VPC 엔드포인트 전용 (vpce_only = true, 기본 끔): 01-network S3 gateway endpoint로 오지 않은 요청 거부
  #   예외: 차단 예외 역할(exempt_role_arns: Terraform·백업·관리 역할), AWS 서비스 주체(로그 전달 등)
  vpce_statements = var.vpce_only ? [{
    Sid       = "DenyOutsideVpcEndpoint"
    Effect    = "Deny"
    Principal = "*"
    Action    = "s3:*"
    Resource  = ["{bucket_arn}", "{bucket_arn}/*"]
    Condition = {
      StringNotEquals = { "aws:SourceVpce" = try(local.network.endpoints.gateway.s3, "") }
      ArnNotLike      = { "aws:PrincipalArn" = local.exempt_role_arns }
      Bool            = { "aws:PrincipalIsAWSService" = "false" }
    }
  }] : []

  # CloudFront (OAC): 배포 ARN이 있으면 그 배포만 읽기 허용
  cloudfront_statements = var.cloudfront && length(var.cloudfront_distribution_arns) > 0 ? [{
    Sid       = "AllowCloudFrontRead"
    Effect    = "Allow"
    Principal = { Service = "cloudfront.amazonaws.com" }
    Action    = "s3:GetObject"
    Resource  = "{bucket_arn}/*"
    Condition = { StringEquals = { "AWS:SourceArn" = var.cloudfront_distribution_arns } }
  }] : []
}

module "policy" {
  source     = "../../../aws-iac-terraform-module/module/storage/aws-s3-workload/policy"
  bucket     = module.public_access_block.id # 퍼블릭 접근 차단이 먼저 적용된 뒤 (값 참조로 순서 보장. id = 버킷 이름)
  bucket_arn = module.bucket.arn

  policy_statements = concat(local.baseline_statements, local.vpce_statements, local.cloudfront_statements, local.json_statements)
}

output "policy_check" {
  description = "접근 정책 JSON 문장 수 (JSON이 잘못되면 plan에서 막음)"
  value       = length(local.json_statements)

  precondition {
    condition     = local.policy_ok
    error_message = "deployment/s3-core/src/${var.name}.policy.json이 올바른 JSON이 아닙니다 (자리표시자를 바꾼 뒤 검사). { \"Statement\": [ ... ] } 또는 [ ... ] 형식으로 쓰세요."
  }
}

# 경고만 (plan을 막지 않음): 접근 정책 JSON의 Deny 문장에 역할 예외(aws:PrincipalArn)가 없으면
#   Terraform·AWS Backup·콘솔 관리 역할도 막힐 수 있음 (AWS Backup은 서비스 주체가 아니라 백업 역할로 S3를 호출)
locals {
  json_deny_without_exempt = [
    for s in local.json_statements : try(s.Sid, "(Sid 없음)")
    if try(s.Effect, "") == "Deny" && !strcontains(jsonencode(try(s.Condition, {})), "aws:PrincipalArn")
  ]
}

check "policy_deny_exempt" {
  assert {
    condition     = length(local.json_deny_without_exempt) == 0
    error_message = "${var.name}: 접근 정책 JSON의 Deny 문장에 역할 예외가 없습니다 (${join(", ", local.json_deny_without_exempt)}). 의도한 것이 아니면 Condition에 \"ArnNotLike\": { \"aws:PrincipalArn\": {exempt_roles} }를 넣으세요. 빠지면 Terraform·AWS Backup·콘솔 관리 역할도 막힙니다."
  }
}
