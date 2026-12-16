# 02-s3 단계 루트 검사 (plan만, mock provider). terraform.tfvars 값을 사용합니다.
variables {
  # 사이트 src/buckets*.csv를 읽지 않음 (CSV를 넣은 사이트에서도 결과가 같게). CSV 검사 run은 값을 직접 넣음
  buckets_csv = ""
}

mock_provider "aws" {
  mock_data "aws_ssm_parameter" {
    defaults = { insecure_value = "{\"backup_tag_keys\":{\"daily\":\"Backup-daily\",\"pitr\":\"Backup-pitr\"}}" }
  }
  mock_data "aws_ssm_parameters_by_path" {
    defaults = { names = [], values = [] }
  }
  mock_data "aws_caller_identity" {
    defaults = { account_id = "111111111111", arn = "arn:aws:sts::111111111111:assumed-role/role-terraform-iac/session" }
  }
  mock_data "aws_region" {
    defaults = { region = "ap-northeast-2" }
  }
  mock_data "aws_iam_session_context" {
    defaults = { issuer_arn = "arn:aws:iam::111111111111:role/role-terraform-iac" }
  }
  mock_data "aws_partition" {
    defaults = { partition = "aws" }
  }
  mock_resource "aws_s3_bucket" {
    defaults = { arn = "arn:aws:s3:::mock-bucket" }
  }
}

override_data {
  target = data.aws_ssm_parameter.network["base"]
  values = { insecure_value = "{\"site\":\"simple\",\"vpc_id\":\"vpc-1\",\"vpc_name\":\"hw-iac-dev-an2-vpc-simple-01\",\"name_prefix\":\"hw-iac-dev-an2\",\"azs\":[\"ap-northeast-2a\",\"ap-northeast-2b\"],\"resource_tags\":{\"VpcName\":\"simple-vpc\"}}" }
}
override_data {
  target = data.aws_ssm_parameter.network["endpoints"]
  values = { insecure_value = "{\"ids\":{},\"gateway\":{\"s3\":\"vpce-s3gw\"},\"interface\":[],\"vpce_sg_id\":\"sg-1\"}" }
}
override_data {
  target = data.aws_ssm_parameter.bootstrap["kms"]
  values = { insecure_value = "{\"key_arns\":{\"s3\":\"arn:aws:kms:ap-northeast-2:111111111111:key/s3-mock\"},\"source\":{}}" }
}
override_data {
  target = data.aws_ssm_parameter.bootstrap["logs"]
  values = { insecure_value = "{\"bucket\":\"hw-iac-dev-an2-s3-logs-01\",\"bucket_arn\":\"arn:aws:s3:::hw-iac-dev-an2-s3-logs-01\"}" }
}

run "no_buckets_by_default" {
  command = plan
  assert {
    condition     = length(module.bucket) == 0 && length(module.contract) == 0
    error_message = "기본은 버킷 없음"
  }
}

run "bucket_security_defaults" {
  # 보안 기본값: 이름, s3 CMK, 암호화 강제 문장, 접근 로그 경로. 백업·CloudFront 태그 없음
  command = plan
  variables {
    buckets = { files = {} }
  }
  assert {
    condition = (
      module.bucket["files"].settings.name == "hw-iac-dev-an2-s3-files-01" &&
      output.s3_kms_key_arn == "arn:aws:kms:ap-northeast-2:111111111111:key/s3-mock" &&
      jsonencode(module.bucket["files"].settings.statement_sids) == jsonencode(["DenyWrongKmsKey", "DenyOtherEncryption", "DenyKmsWithoutKeyId"]) &&
      module.bucket["files"].settings.log_prefix == "hw-iac-dev-an2-vpc-simple-01/s3/hw-iac-dev-an2-s3-files-01/" &&
      !contains(keys(module.bucket["files"].settings.tags), "Backup-daily") && !contains(keys(module.bucket["files"].settings.tags), "Use-cloudfront")
    )
    error_message = "보안 기본값: ${jsonencode(module.bucket["files"].settings)}"
  }
}

run "backup_and_cloudfront" {
  # backup → Backup-daily·pitr 태그, cloudfront → Use-cloudfront 태그 + CloudFront 단계 배포 ARN이 있으면 읽기 허용 문장
  command = plan
  override_data {
    target = data.aws_ssm_parameters_by_path.cdn
    values = { names = ["/iac/simple/03-cdn/cloudfront"], values = ["{\"static\":[\"arn:aws:cloudfront::111111111111:distribution/E123\"]}"] }
  }
  variables {
    buckets = { static = { backup = true, cloudfront = true } }
  }
  assert {
    condition = (
      module.bucket["static"].settings.tags["Backup-daily"] == "true" && module.bucket["static"].settings.tags["Backup-pitr"] == "true" &&
      module.bucket["static"].settings.tags["Use-cloudfront"] == "true" &&
      module.bucket["static"].settings.oac_name == "hw-iac-dev-an2-oac-static-01" &&
      contains(module.bucket["static"].settings.statement_sids, "AllowCloudFrontRead")
    )
    error_message = "백업·CloudFront: ${jsonencode(module.bucket["static"].settings)}"
  }
}

run "cloudfront_tag_without_distribution" {
  # CloudFront 단계가 아직 없으면 태그만 붙고 허용 문장은 없음
  command = plan
  variables {
    buckets = { static = { cloudfront = true } }
  }
  assert {
    condition     = module.bucket["static"].settings.tags["Use-cloudfront"] == "true" && !contains(module.bucket["static"].settings.statement_sids, "AllowCloudFrontRead")
    error_message = "CloudFront 배포 없음: ${jsonencode(module.bucket["static"].settings.statement_sids)}"
  }
}

run "policy_json_placeholders" {
  # 접근 정책 JSON: 자리표시자를 실제 값으로 바꾸고 보안 기본 문장 뒤에 붙임 (s3-core 직접)
  command = apply # 버킷 ARN은 만든 뒤에 정해짐 (mock)
  module { source = "../deployment/s3-core" }
  variables {
    network     = { base = { site = "simple", vpc_id = "vpc-1", vpc_name = "hw-iac-dev-an2-vpc-simple-01", name_prefix = "hw-iac-dev-an2", resource_tags = {} }, endpoints = { gateway = { s3 = "vpce-s3gw" } } }
    name        = "s3-files"
    kms_key_arn = "arn:aws:kms:ap-northeast-2:111111111111:key/s3-mock"
    policy_json = "{\"Statement\":[{\"Sid\":\"DenyOutsideVpcEndpoint\",\"Effect\":\"Deny\",\"Principal\":\"*\",\"Action\":\"s3:*\",\"Resource\":[\"{bucket_arn}\",\"{bucket_arn}/*\"],\"Condition\":{\"StringNotEquals\":{\"aws:SourceVpce\":\"{vpce_s3}\"},\"ArnNotLike\":{\"aws:PrincipalArn\":{exempt_roles}}}}]}"
  }
  assert {
    condition     = output.policy_check == 1 && jsonencode(output.settings.statement_sids) == jsonencode(["DenyWrongKmsKey", "DenyOtherEncryption", "DenyKmsWithoutKeyId", "DenyOutsideVpcEndpoint"]) && strcontains(local.policy_text, "vpce-s3gw") && strcontains(local.policy_text, "role/role-terraform-iac") && strcontains(local.policy_text, "role/hw-iac-dev-an2-role-backup-01") && output.settings.vpce_only == false
    error_message = "JSON 정책: ${local.policy_text}"
  }
  assert {
    # aws:kms만 주고 키 ID를 뺀 요청 거부 (빼면 aws/s3 관리형 키가 쓰임)
    condition     = jsonencode(local.baseline_statements[2].Condition) == jsonencode({ Null = { "s3:x-amz-server-side-encryption" = "false", "s3:x-amz-server-side-encryption-aws-kms-key-id" = "true" } }) && local.baseline_statements[2].Effect == "Deny"
    error_message = "키 ID 없는 aws:kms 거부 문: ${jsonencode(local.baseline_statements[2])}"
  }
}

run "reject_bad_policy_json" {
  command = plan
  module { source = "../deployment/s3-core" }
  variables {
    network     = { base = { site = "simple", vpc_id = "vpc-1", vpc_name = "v", name_prefix = "hw-iac-dev-an2", resource_tags = {} }, endpoints = { gateway = {} } }
    name        = "s3-files"
    kms_key_arn = "arn:aws:kms:ap-northeast-2:111111111111:key/s3-mock"
    policy_json = "{\"Statement\": [ { \"Sid\": \"x\", } ]"
  }
  expect_failures = [output.policy_check]
}

run "csv_creates_buckets" {
  # CSV만으로 버킷 생성 (BOM·Windows 줄바꿈 허용). 빈칸은 tfvars 기본값
  command = plan
  variables {
    buckets_csv = "﻿no,name,backup,noncurrent_days,transition_days,storage_class,expiration_days,object_lock_mode,object_lock_days,cloudfront,access_log,memo\r\n1,files,TRUE,,90,,,,,,,업무\r\n2,audit,,,,,,COMPLIANCE,365,,false,감사\r\n"
  }
  assert {
    condition = (
      jsonencode(output.buckets_csv_check) == jsonencode(["audit", "files"]) &&
      module.bucket["files"].settings.tags["Backup-daily"] == "true" &&
      module.bucket["audit"].settings.object_lock.mode == "COMPLIANCE" && module.bucket["audit"].settings.log_prefix == null
    )
    error_message = "CSV 버킷: ${jsonencode(output.buckets_csv_check)}"
  }
}

run "reject_bad_bucket_csv_rows" {
  command = plan
  variables {
    buckets     = { dup = {} }
    buckets_csv = "no,name,storage_class,object_lock_mode,object_lock_days\n1,a,GLACIER_X,,\n1,b,,COMPLIANCE,\n3,dup,,,\n"
  }
  expect_failures = [output.buckets_csv_check]
}

run "bucket_csv_example_file_valid" {
  # src/buckets.example.csv 예제가 형식에 맞는지 (복사해서 쓰는 예제라 항상 통과해야 함)
  command = plan
  variables {
    buckets_csv = file("src/buckets.example.csv")
  }
  assert {
    condition     = jsonencode(output.buckets_csv_check) == jsonencode(["audit", "files", "static"])
    error_message = "예제 CSV: ${jsonencode(output.buckets_csv_check)}"
  }
}

run "csv_bucket_matches_tfvars_defaults" {
  # 빈칸만 있는 CSV 버킷과 기본값만 쓴 tfvars 버킷은 같은 설정 (CSV 기본값이 variables.tf와 어긋나면 실패)
  command = plan
  variables {
    buckets     = { tfv = {} }
    buckets_csv = "no,name\n1,csv\n"
  }
  assert {
    condition = (
      jsonencode({ for k, v in module.bucket["tfv"].settings : k => v if !contains(["name", "log_prefix"], k) }) ==
      jsonencode({ for k, v in module.bucket["csv"].settings : k => v if !contains(["name", "log_prefix"], k) })
    )
    error_message = "tfvars ${jsonencode(module.bucket["tfv"].settings)} / CSV ${jsonencode(module.bucket["csv"].settings)}"
  }
}

run "vpce_only_with_exempt_roles" {
  # vpce_only = true: VPC 엔드포인트 밖 요청 거부 문장 + 예외 = Terraform 실행 역할, 백업 역할(이름 규칙), admin_role_arns
  command = plan
  variables {
    buckets         = { files = { vpce_only = true } }
    admin_role_arns = ["arn:aws:iam::111111111111:role/ConsoleAdmin"]
  }
  assert {
    condition = (
      contains(module.bucket["files"].settings.statement_sids, "DenyOutsideVpcEndpoint") &&
      jsonencode(module.bucket["files"].settings.exempt_roles) == jsonencode(["arn:aws:iam::111111111111:role/role-terraform-iac", "arn:aws:iam::111111111111:role/hw-iac-dev-an2-role-backup-01", "arn:aws:iam::111111111111:role/ConsoleAdmin"])
    )
    error_message = "VPC 엔드포인트 전용: ${jsonencode(module.bucket["files"].settings)}"
  }
}

run "vpce_only_off_by_default" {
  command = plan
  variables {
    buckets = { files = {} }
  }
  assert {
    condition     = !contains(module.bucket["files"].settings.statement_sids, "DenyOutsideVpcEndpoint") && module.bucket["files"].settings.vpce_only == false && module.bucket["files"].settings.oac_name == null
    error_message = "기본은 차단 끔: ${jsonencode(module.bucket["files"].settings.statement_sids)}"
  }
}

run "reject_vpce_only_without_endpoint" {
  command = plan
  override_data {
    target = data.aws_ssm_parameter.network["endpoints"]
    values = { insecure_value = "{\"ids\":{},\"gateway\":{},\"interface\":[],\"vpce_sg_id\":\"sg-1\"}" }
  }
  variables {
    buckets = { files = { vpce_only = true } }
  }
  expect_failures = [output.vpce_check]
}

run "warn_deny_without_exempt" {
  # JSON Deny 문장에 역할 예외가 없으면 경고 (check). AWS Backup 역할이 막히는 실수를 plan에서 알림
  command = apply # 버킷 ARN은 만든 뒤에 정해짐 (mock)
  module { source = "../deployment/s3-core" }
  variables {
    network     = { base = { site = "simple", vpc_id = "vpc-1", vpc_name = "v", name_prefix = "hw-iac-dev-an2", resource_tags = {} }, endpoints = { gateway = { s3 = "vpce-s3gw" } } }
    name        = "s3-files"
    kms_key_arn = "arn:aws:kms:ap-northeast-2:111111111111:key/s3-mock"
    policy_json = "[{\"Sid\":\"DenyAll\",\"Effect\":\"Deny\",\"Principal\":\"*\",\"Action\":\"s3:DeleteObject\",\"Resource\":\"{bucket_arn}/*\"}]"
  }
  expect_failures = [check.policy_deny_exempt]
}
