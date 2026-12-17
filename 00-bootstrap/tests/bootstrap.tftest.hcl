# 버킷에 prevent_destroy가 있어서 apply 후 정리(destroy)를 할 수 없으므로 plan으로만 검사합니다.
# 이름 규칙 앞부분 (테스트 값)
variables {
  naming = { company = "hw", service = "iac", env = "dev", vpc = "simple" }
}

mock_provider "aws" {
  mock_data "aws_caller_identity" {
    defaults = { account_id = "111111111111" }
  }
  mock_data "aws_region" {
    defaults = { region = "ap-northeast-2" }
  }
  mock_data "aws_iam_policy_document" {
    defaults = { json = "{\"Version\":\"2012-10-17\",\"Statement\":[]}" }
  }
  mock_data "aws_partition" {
    defaults = { partition = "aws" }
  }
}

run "defaults" {
  command = plan
  assert {
    condition     = module.state_bucket.bucket == "hw-iac-dev-an2-s3-tfstate-01"
    error_message = "state bucket: ${module.state_bucket.bucket}"
  }
  assert {
    condition     = module.log_bucket["this"].bucket == "hw-iac-dev-an2-s3-logs-01"
    error_message = "log bucket: ${module.log_bucket["this"].bucket}"
  }
  assert {
    condition     = one([for r in module.log_lifecycle["this"].rules : r.expiration_days]) == 365
    error_message = "로그 보관 기간 기본값은 365일"
  }
}

run "tools_bucket_default" {
  command = plan
  assert {
    condition     = module.tools_bucket["this"].bucket == "hw-iac-dev-an2-s3-tools-01" && length(module.tools_logging) == 1
    error_message = "tools bucket: ${module.tools_bucket["this"].bucket}, 접근 로그 ${length(module.tools_logging)}"
  }
}

run "tools_bucket_off" {
  command = plan
  variables {
    create_tools_bucket = false
  }
  assert {
    condition     = length(module.tools_bucket) == 0 && !contains(keys(module.parameters.names), "tools")
    error_message = "create_tools_bucket = false면 버킷·파라미터 없음"
  }
}

run "central_logs_without_local_log_bucket" {
  command = plan
  variables {
    create_log_bucket = false
    # 중앙 로그 계정을 쓰므로 CloudWatch 로그도 중앙 destination으로
    cloudwatch_logs_destination_arn = "arn:aws:logs:ap-northeast-2:333333333333:destination:central-cwlogs"
    # 로그를 중앙화하면 CloudTrail도 중앙 로그 버킷으로
    cloudtrail = { bucket_name = "central-logs-bucket" }
  }
  assert {
    condition     = length(module.log_bucket) == 0 && output.cloudtrail_check.bucket == "central-logs-bucket" && length(local.cloudtrail_bucket_statements) == 0
    error_message = "logs=${length(module.log_bucket)}"
  }
}

run "account_security_defaults" {
  command = plan
  assert {
    condition     = module.ebs_encryption_by_default[0].enabled == true
    error_message = "EBS 기본 암호화가 켜져야 함"
  }
  assert {
    condition     = module.imds_defaults[0].http_tokens == "required"
    error_message = "IMDSv2 필수여야 함"
  }
  assert {
    condition     = alltrue(values(module.s3_account_public_access_block[0].settings))
    error_message = "계정 S3 퍼블릭 차단 4개 모두 true여야 함: ${jsonencode(module.s3_account_public_access_block[0].settings)}"
  }
  assert {
    condition     = toset(keys(module.parameters.names)) == toset(["state", "logs", "kms", "naming", "tools", "deploy"])
    error_message = "파라미터: ${jsonencode(keys(module.parameters.names))}"
  }
}

run "one_cmk_per_resource_by_default" {
  command = plan
  assert {
    # 리소스별 키(ebs, s3, logs)만 만들고, state 버킷은 s3 키를 같이 씀
    condition     = jsonencode(local.kms_key_source) == jsonencode({ ebs = "local", logs = "local", s3 = "local", tfstate = "same-as-s3" }) && toset(keys(module.kms_key)) == toset(["ebs", "s3", "logs"])
    error_message = "키: ${jsonencode(local.kms_key_source)}"
  }
}

run "separate_tfstate_key_option" {
  command = plan
  variables {
    separate_tfstate_key = true
  }
  assert {
    condition     = toset(keys(module.kms_key)) == toset(["ebs", "s3", "logs", "tfstate"]) && local.kms_key_source.tfstate == "local"
    error_message = "tfstate 분리: ${jsonencode(local.kms_key_source)}"
  }
}

run "central_cmk_when_given" {
  command = plan
  variables {
    central_kms_key_arns = {
      s3      = "arn:aws:kms:ap-northeast-2:222222222222:key/11111111-2222-3333-4444-555555555555"
      tfstate = "arn:aws:kms:ap-northeast-2:222222222222:key/66666666-2222-3333-4444-555555555555"
      logs    = "arn:aws:kms:ap-northeast-2:222222222222:key/77777777-2222-3333-4444-555555555555"
    }
  }
  assert {
    # s3, tfstate, logs는 중앙 키 (옵션을 켜지 않아도 중앙 tfstate 키가 있으면 분리), ebs는 이 계정 키
    condition     = toset(keys(module.kms_key)) == toset(["ebs"]) && local.kms_key_arns.tfstate == "arn:aws:kms:ap-northeast-2:222222222222:key/66666666-2222-3333-4444-555555555555" && local.kms_key_source.tfstate == "central" && local.kms_key_arns.logs == "arn:aws:kms:ap-northeast-2:222222222222:key/77777777-2222-3333-4444-555555555555"
    error_message = "중앙 키 사용: ${jsonencode(local.kms_key_source)}"
  }
}

run "reject_alias_as_central_key" {
  command = plan
  variables {
    central_kms_key_arns = { s3 = "arn:aws:kms:ap-northeast-2:222222222222:alias/central-s3" }
  }
  expect_failures = [var.central_kms_key_arns]
}

run "log_subscription_on_by_default" {
  command = plan
  assert {
    # 기본(standalone): 구독 켬 (사용자 결정 2026-12-16)
    condition     = length(module.cwlogs_firehose) == 1 && length(module.cwlogs_account_subscription) == 1 && output.cloudwatch_logs_to_s3.subscription
    error_message = "기본 구독: ${jsonencode(output.cloudwatch_logs_to_s3)}"
  }
}

run "log_subscription_explicitly_off" {
  command = plan
  variables {
    enable_log_subscription = false
  }
  assert {
    # false: Firehose 등 준비만, 계정 구독 정책은 없음
    condition     = length(module.cwlogs_firehose) == 1 && length(module.cwlogs_account_subscription) == 0 && !output.cloudwatch_logs_to_s3.subscription
    error_message = "구독 끔: ${jsonencode(output.cloudwatch_logs_to_s3)}"
  }
}

run "cloudwatch_logs_exported_to_s3" {
  command = plan
  variables {
    enable_log_subscription = true
  }
  assert {
    # 로그 그룹 이름 경로로 저장 (계정 단위 Firehose 오류 로그 그룹은 만들지 않음: 로그는 모두 VPC 이름으로 시작)
    condition     = length(module.cwlogs_firehose) == 1 && length(module.cwlogs_account_subscription) == 1 && output.cloudwatch_logs_to_s3.mode == "local"
    error_message = "CloudWatch Logs → S3 구성: ${jsonencode(output.cloudwatch_logs_to_s3)}"
  }
}

run "cloudwatch_logs_export_explicitly_off" {
  command = plan
  variables {
    create_log_bucket     = false
    cloudtrail            = { bucket_name = "central-logs-bucket" } # 로그 버킷이 없으면 CloudTrail은 중앙 버킷으로
    cloudwatch_logs_to_s3 = false
  }
  assert {
    # 내보내지 않으려면 cloudwatch_logs_to_s3 = false로 명시
    condition     = length(module.cwlogs_firehose) == 0 && output.cloudwatch_logs_to_s3 == null
    error_message = "명시적으로 끈 경우 Firehose를 만들면 안 됨"
  }
}

run "reject_cloudwatch_export_without_destination" {
  command = plan
  variables {
    # 켜져 있는데(기본값) 보낼 곳이 없음 → 조용히 꺼지지 않고 plan에서 막힘
    create_log_bucket = false
    cloudtrail        = { bucket_name = "central-logs-bucket" } # 로그 버킷이 없으면 CloudTrail은 중앙 버킷으로
  }
  expect_failures = [var.cloudwatch_logs_to_s3]
}

run "reject_lifecycle_ia_too_early" {
  command = plan
  variables {
    log_transition_ia_days = 10
  }
  expect_failures = [var.log_transition_ia_days]
}

run "reject_lifecycle_glacier_too_close_to_ia" {
  command = plan
  variables {
    log_transition_ia_days      = 30
    log_transition_glacier_days = 45
  }
  expect_failures = [var.log_transition_glacier_days]
}

run "reject_retention_not_after_glacier" {
  command = plan
  variables {
    log_retention_days = 30
  }
  expect_failures = [var.log_retention_days]
}

run "lifecycle_with_ia_ok" {
  command = plan
  variables {
    log_transition_ia_days      = 30
    log_transition_glacier_days = 90
  }
  assert {
    condition     = length(module.log_lifecycle["this"].rules[0].transitions) == 2
    error_message = "IA + Glacier: ${jsonencode(module.log_lifecycle["this"].rules[0].transitions)}"
  }
}

run "reject_central_key_other_region" {
  command = plan
  variables {
    central_kms_key_arns = { s3 = "arn:aws:kms:us-east-1:222222222222:key/11111111-2222-3333-4444-555555555555" }
  }
  expect_failures = [var.central_kms_key_arns]
}

run "reject_destination_other_region" {
  command = plan
  variables {
    cloudwatch_logs_destination_arn = "arn:aws:logs:us-east-1:333333333333:destination:central-cwlogs"
  }
  expect_failures = [var.cloudwatch_logs_destination_arn]
}

run "cloudwatch_logs_to_central_destination" {
  command = plan
  variables {
    cloudwatch_logs_destination_arn = "arn:aws:logs:ap-northeast-2:333333333333:destination:central-cwlogs"
    enable_log_subscription         = true
  }
  assert {
    # 중앙 destination이면 이 계정 Firehose 없이 구독 필터만
    condition     = length(module.cwlogs_firehose) == 0 && length(module.cwlogs_account_subscription) == 1 && output.cloudwatch_logs_to_s3.mode == "central"
    error_message = "중앙 destination: ${jsonencode(output.cloudwatch_logs_to_s3)}"
  }
}

run "log_bucket_lifecycle_default" {
  command = plan
  assert {
    # 기본: 30일 후 Glacier로 바로 (IA 단계 없음), 365일 후 삭제
    condition     = jsonencode(module.log_lifecycle["this"].rules[0].transitions) == jsonencode([{ days = 30, storage_class = "GLACIER" }]) && module.log_lifecycle["this"].rules[0].expiration_days == 365
    error_message = "수명 주기: ${jsonencode(module.log_lifecycle["this"].rules)}"
  }
}

run "elb_log_policy_restricted_to_own_load_balancers" {
  command = plan
  # 정책 JSON에 버킷 ARN이 들어가 plan 시점에 모르므로, 이 테스트에서만 버킷 ARN을 정해 둠
  override_resource {
    target          = module.log_bucket["this"].aws_s3_bucket.this[0]
    override_during = plan
    values          = { arn = "arn:aws:s3:::hw-iac-dev-an2-s3-logs-01", id = "hw-iac-dev-an2-s3-logs-01", bucket = "hw-iac-dev-an2-s3-logs-01" }
  }
  assert {
    # 예전 방식(리전 ELB 계정 주체)은 없고, 새 방식은 이 계정 로드밸런서로 출처 제한
    condition = (
      !strcontains(module.log_policy["this"].policy, "600734575887") &&
      strcontains(module.log_policy["this"].policy, "arn:aws:elasticloadbalancing:ap-northeast-2:111111111111:loadbalancer/*")
    )
    error_message = "ELB 로그 정책: ${module.log_policy["this"].policy}"
  }
}

run "log_bucket_versioning_with_noncurrent_cleanup" {
  command = plan
  assert {
    # 로그 버킷 버전 관리 + 이전 버전 정리(기본 30일)
    condition     = length(module.log_versioning) == 1 && module.log_lifecycle["this"].rules[0].noncurrent_days == 30
    error_message = "로그 버킷 버전 관리/이전 버전 정리: ${jsonencode(module.log_lifecycle["this"].rules[0])}"
  }
}

run "operation_mode_enable_and_item_override" {
  command = plan
  variables {
    operation_mode      = "enable"
    deletion_protection = { kms_keys = false }
  }
  assert {
    # 운영 모드: 버킷은 보호, 항목 선택으로 KMS만 삭제 가능
    condition     = local.protect.buckets && !local.protect.kms_keys && length(module.kms_key) == 3
    error_message = "보호 선택: ${jsonencode(local.protect)}"
  }
}

run "reject_retention_shorter_than_glacier_minimum" {
  command = plan
  variables {
    # Glacier 30일 전환 후 60일에 삭제 → Glacier 보관 30일 (< 최소 90일) → 조기 삭제 요금
    log_retention_days = 100
  }
  expect_failures = [var.log_retention_days]
}

run "retention_at_glacier_minimum_ok" {
  command = plan
  variables {
    log_retention_days = 120 # 30 + 90
  }
  assert {
    condition     = module.log_lifecycle["this"].rules[0].expiration_days == 120
    error_message = "Glacier 전환 + 90일 = 120일은 허용"
  }
}

run "naming_prefix_published" {
  # 이름 앞부분: <회사>-<서비스>-<환경>-<리전 코드>, 리전 코드는 리전에서 자동 (ap-northeast-2 → an2)
  command = plan
  assert {
    condition     = local.name_prefix == "hw-iac-dev-an2" && local.cwlogs_name == "hw-iac-dev-an2-fh-cwlogs-01"
    error_message = "접두어: ${local.name_prefix}"
  }
}

run "reject_hyphen_in_naming_parts" {
  command = plan
  variables {
    naming = { company = "hw-x", service = "iac", env = "dev", vpc = "simple" }
  }
  expect_failures = [var.naming]
}

run "log_path_query_puts_vpc_first" {
  # S3 경로 <VPC 이름>/<유형>/…: AWS가 정하는 로그 그룹(/aws/…, RDSOSMetrics)에는 VPC 이름을 앞에 붙임
  command = plan
  assert {
    condition     = local.vpc_name == "hw-iac-dev-an2-vpc-simple-01"
    error_message = "VPC 이름: ${local.vpc_name}"
  }
  assert {
    condition = alltrue([
      strcontains(local.cwlogs_path_query, "\"hw-iac-dev-an2-vpc-simple-01/\" + ($g | ltrimstr(\"/aws/\"))"),
      strcontains(local.cwlogs_path_query, "\"hw-iac-dev-an2-vpc-simple-01/rds/RDSOSMetrics\""),
      strcontains(local.cwlogs_path_query, "then \"_control\""),
    ])
    error_message = "경로 식: ${local.cwlogs_path_query}"
  }
}

run "reject_hyphen_in_vpc_name" {
  command = plan
  variables {
    naming = { company = "hw", service = "iac", env = "dev", vpc = "ia-test" }
  }
  expect_failures = [var.naming]
}

run "cloudtrail_to_local_log_bucket" {
  # 기본: 이 계정 로그 버킷 <VPC>/cloudtrail/<추적 이름>/ 으로. 버킷 정책에 이 추적만 허용하는 문장 2개
  command = plan
  assert {
    condition = (
      output.cloudtrail_check.prefix == "${local.vpc_name}/cloudtrail/${local.name_prefix}-ct-main-01" &&
      length(module.cloudtrail) == 1 &&
      jsonencode([for s in local.cloudtrail_bucket_statements : s.Sid]) == jsonencode(["CloudTrailAclCheck", "CloudTrailWrite"])
    )
    error_message = "CloudTrail: ${jsonencode(output.cloudtrail_check)}"
  }
}

run "cloudtrail_off_for_org_trail" {
  # 조직 추적이 이 계정을 기록하면 끔
  command = plan
  variables {
    cloudtrail = { enabled = false }
  }
  assert {
    condition     = length(module.cloudtrail) == 0 && length(local.cloudtrail_bucket_statements) == 0
    error_message = "CloudTrail 끔"
  }
}

run "reject_cloudtrail_without_bucket" {
  command = plan
  variables {
    create_log_bucket               = false
    cloudwatch_logs_destination_arn = "arn:aws:logs:ap-northeast-2:333333333333:destination:central-cwlogs"
  }
  expect_failures = [output.cloudtrail_check]
}

# ── 배포 방식 (deploy_mode, 2026-12-15) ──
run "mode_standalone_by_default" {
  # 기본은 이전 동작과 같음: 계정 기본값 모두 관리, 실행 역할 없음
  command = plan
  assert {
    condition     = var.deploy_mode == "standalone" && alltrue(values(output.deploy_mode.manages)) && output.deploy_mode.exec_role == null && length(module.exec_role) == 0
    error_message = "standalone: ${jsonencode(output.deploy_mode)}"
  }
  assert {
    condition     = length(module.ebs_default_kms_key) == 1 && length(module.backup_region_settings) == 1 && length(module.rds_os_metrics_log) == 1 && length(module.cloudtrail) == 1
    error_message = "standalone은 계정 기본값·CloudTrail·RDSOSMetrics를 관리"
  }
  assert {
    condition     = local.deploy_info.mode == "standalone" && local.deploy_info.runner_account_id == null
    error_message = "deploy 파라미터: ${jsonencode(local.deploy_info)}"
  }
}

run "mode_with_cicd_skips_account_defaults" {
  # 한 계정에 CI/CD 포함: 계정·리전 기본값은 cicd 00-bootstrap이 관리 → 건너뜀, 같은 계정 Runner용 실행 역할
  command = plan
  variables {
    deploy_mode = "with_cicd"
  }
  assert {
    condition     = length(module.ebs_encryption_by_default) == 0 && length(module.ebs_default_kms_key) == 0 && length(module.imds_defaults) == 0 && length(module.s3_account_public_access_block) == 0 && length(module.backup_region_settings) == 0
    error_message = "with_cicd: 계정 기본값을 만들면 안 됨"
  }
  assert {
    condition     = length(module.rds_os_metrics_log) == 0 && length(module.cloudtrail) == 0 && length(local.cloudtrail_bucket_statements) == 0
    error_message = "with_cicd: CloudTrail·RDSOSMetrics도 cicd 00-bootstrap이 관리"
  }
  assert {
    # CloudWatch Logs 계정 구독도 cicd 00-bootstrap이 함 (둘 다 켜면 이중 전송). Firehose 준비는 그대로
    condition     = length(module.cwlogs_account_subscription) == 0 && length(module.cwlogs_firehose) == 1 && !output.deploy_mode.manages.log_subscription
    error_message = "with_cicd: 로그 구독은 cicd 00-bootstrap이 관리"
  }
  assert {
    condition     = module.exec_role[0].name == "hw-iac-dev-an2-role-terraform-01" && output.deploy_mode.exec_role.trusted == "arn:aws:iam::111111111111:role/*-role-runner-01"
    error_message = "with_cicd 실행 역할: ${jsonencode(output.deploy_mode.exec_role)}"
  }
  assert {
    # 같은 계정 → Runner 계정 = 이 계정 (04-eks는 공유 없이 둠)
    condition     = local.deploy_info == { mode = "with_cicd", runner_account_id = "111111111111" }
    error_message = "deploy 파라미터: ${jsonencode(local.deploy_info)}"
  }
  assert {
    # 계정 단위 파라미터·버킷·키는 그대로 (사이트 단계가 읽음)
    condition     = toset(keys(module.parameters.names)) == toset(["state", "logs", "kms", "naming", "tools", "deploy"])
    error_message = "파라미터: ${jsonencode(keys(module.parameters.names))}"
  }
}

run "mode_with_cicd_item_override" {
  # 항목 값이 방식 기본값보다 우선 (예: 이 사이트 쪽에서 CloudTrail은 따로 둠)
  command = plan
  variables {
    deploy_mode = "with_cicd"
    cloudtrail  = { enabled = true }
  }
  assert {
    condition     = length(module.cloudtrail) == 1 && length(module.ebs_default_kms_key) == 0
    error_message = "항목 값 우선: ${jsonencode(output.deploy_mode.manages)}"
  }
}

run "mode_service_trusts_devops_runner" {
  # 계정 분리: 계정 기본값은 여기서 관리, DevOps 계정 Runner용 실행 역할
  command = plan
  variables {
    deploy_mode = "service"
    cicd_runner = { account_id = "222222222222" }
  }
  assert {
    condition     = alltrue(values(output.deploy_mode.manages)) && output.deploy_mode.exec_role.trusted == "arn:aws:iam::222222222222:role/*-role-runner-01"
    error_message = "service: ${jsonencode(output.deploy_mode)}"
  }
  assert {
    condition     = module.exec_role_policy[0].policy_arns == { admin = "arn:aws:iam::aws:policy/AdministratorAccess" }
    error_message = "실행 역할 권한 기본값: ${jsonencode(module.exec_role_policy[0].policy_arns)}"
  }
  assert {
    # 04-eks가 DNS 전달 값을 이 계정(DevOps)에 공유
    condition     = local.deploy_info == { mode = "service", runner_account_id = "222222222222" }
    error_message = "deploy 파라미터: ${jsonencode(local.deploy_info)}"
  }
}

run "reject_service_without_devops_account" {
  command = plan
  variables {
    deploy_mode = "service"
  }
  expect_failures = [var.cicd_runner]
}

run "reject_unknown_deploy_mode" {
  command = plan
  variables {
    deploy_mode = "controltower"
  }
  expect_failures = [var.deploy_mode]
}

# 파이프라인 ENV(-var environment=)는 naming.env와 같아야 함
run "environment_matches_naming_env" {
  command = plan
  variables {
    environment = "dev"
  }
  assert {
    condition     = module.state_bucket.bucket == "hw-iac-dev-an2-s3-tfstate-01"
    error_message = "state bucket: ${module.state_bucket.bucket}"
  }
}

run "reject_environment_not_naming_env" {
  command = plan
  variables {
    environment = "prd"
  }
  expect_failures = [var.environment]
}
