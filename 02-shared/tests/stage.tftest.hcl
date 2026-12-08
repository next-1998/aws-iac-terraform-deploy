# 02-shared 단계 루트 검사 (plan만, mock provider). terraform.tfvars 값을 사용합니다.
mock_provider "aws" {
  mock_data "aws_iam_policy_document" {
    defaults = { json = "{\"Version\":\"2012-10-17\",\"Statement\":[]}" }
  }
  mock_data "aws_region" {
    defaults = { region = "ap-northeast-2" }
  }
  mock_data "aws_partition" {
    defaults = { partition = "aws" }
  }
  mock_data "aws_caller_identity" {
    defaults = { account_id = "111111111111" }
  }
}

override_data {
  target = data.aws_ssm_parameter.network["base"]
  values = { insecure_value = "{\"contract_version\":1,\"site\":\"simple\",\"layout_version\":\"v1\",\"vpc_id\":\"vpc-1\",\"vpc_name\":\"hw-iac-dev-an2-vpc-simple-01\",\"name_prefix\":\"hw-iac-dev-an2\",\"azs\":[\"ap-northeast-2a\",\"ap-northeast-2b\"],\"az_short\":{\"ap-northeast-2a\":\"a\",\"ap-northeast-2b\":\"b\"},\"vpc_cidrs\":[\"10.227.0.0/23\"],\"primary_cidr\":\"10.227.0.0/23\",\"extra_routable\":[],\"internal_cidr\":null,\"enable_public\":false,\"resource_tags\":{\"VpcName\":\"simple-vpc\"}}" }
}

override_data {
  target = data.aws_ssm_parameter.network["dns"]
  values = { insecure_value = "{\"zone_name\":\"simple.example.com\",\"private_zone_id\":\"ZPRIV\",\"public_zone_id\":null,\"parent_zone_id\":null}" }
}
override_data {
  target = data.aws_ssm_parameter.network["subnets"]
  values = { insecure_value = "{\"ids\":{\"vpce\":{\"ap-northeast-2a\":\"subnet-va\",\"ap-northeast-2b\":\"subnet-vb\"}},\"cidrs\":{},\"manual\":{}}" }
}
override_data {
  target = data.aws_ssm_parameter.network["endpoints"]
  values = { insecure_value = "{\"ids\":{},\"gateway\":{\"s3\":\"vpce-s3\"},\"interface\":[\"ssm\",\"ec2\",\"logs\",\"monitoring\"],\"vpce_sg_id\":\"sg-vpce\",\"vpce_capacity\":11,\"vpce_reserved_ips\":1}" }
}

# 폐쇄망: 인증서 검증용 상위 존은 shared-common이 직접 찾음 (01-network는 public 존을 만들 때만 찾음)
override_data {
  target = module.shared_common.data.aws_route53_zone.parent[0]
  values = { zone_id = "ZPARENT" }
}
override_resource {
  target          = module.shared_common.module.acm[0].aws_acm_certificate.this
  override_during = plan
  values = {
    arn = "arn:aws:acm:ap-northeast-2:111111111111:certificate/mock"
    domain_validation_options = [
      { domain_name = "simple.example.com", resource_record_name = "_x.simple.example.com.", resource_record_type = "CNAME", resource_record_value = "_y.acm-validations.aws." },
      { domain_name = "*.simple.example.com", resource_record_name = "_x.simple.example.com.", resource_record_type = "CNAME", resource_record_value = "_y.acm-validations.aws." },
    ]
  }
}

run "writes_shared_bundle" {
  # public 존이 없으면 인증서 검증 레코드는 상위 존(parent)에 들어감
  command = plan
  assert {
    condition     = module.contract.names["shared"] == "/iac/simple/02-shared/shared"
    error_message = "경로: ${jsonencode(module.contract.names)}"
  }
  assert {
    condition     = alltrue([for k, z in module.shared_common.validation_records : z == "ZPARENT"])
    error_message = "검증 레코드 존: ${jsonencode(module.shared_common.validation_records)}"
  }
}

run "shared_cmk_local_by_default" {
  command = plan
  variables {
    alarm_emails = ["ops@example.com"]
  }
  assert {
    # logs 키는 00-bootstrap으로 옮김. 이 단계는 sns만
    condition     = jsonencode(module.shared_common.kms_keys.source) == jsonencode({ sns = "local" })
    error_message = "공용 키: ${jsonencode(module.shared_common.kms_keys.source)}"
  }
}

run "shared_cmk_central_sns" {
  command = plan
  variables {
    alarm_emails         = ["ops@example.com"]
    central_kms_key_arns = { sns = "arn:aws:kms:ap-northeast-2:222222222222:key/11111111-2222-3333-4444-555555555555" }
  }
  assert {
    condition     = jsonencode(module.shared_common.kms_keys.source) == jsonencode({ sns = "central" }) && module.shared_common.kms_keys.key_arns.sns == "arn:aws:kms:ap-northeast-2:222222222222:key/11111111-2222-3333-4444-555555555555"
    error_message = "중앙 sns 키: ${jsonencode(module.shared_common.kms_keys.source)}"
  }
}

run "no_alarm_topic_no_shared_key" {
  command = plan
  assert {
    condition     = length(module.shared_common.kms_keys.key_arns) == 0
    error_message = "알림 토픽이 없으면 공용 키를 만들지 않음: ${jsonencode(module.shared_common.kms_keys.key_arns)}"
  }
}

run "backup_default_plans_and_tag_selection" {
  # 기본: daily(7일)·monthly(365일)·pitr(연속 7일), 볼트 <접두어>-bku-vault-main-01, 대상은 태그 Backup-<플랜> = true AND Site=<site>, 볼트 잠금 없음
  command = plan
  assert {
    condition     = jsonencode(sort(keys(module.backup[0].contract.plans))) == jsonencode(["daily", "monthly", "pitr"])
    error_message = "플랜: ${jsonencode(module.backup[0].contract.plans)}"
  }
  assert {
    condition     = module.backup[0].contract.plans["monthly"].retention_days == 365 && module.backup[0].contract.plans["pitr"].continuous_backup && module.backup[0].contract.vault_name == "hw-iac-dev-an2-bku-vault-main-01"
    error_message = "monthly 보관: ${jsonencode(module.backup[0].contract.plans)}"
  }
  assert {
    condition     = !module.backup[0].settings.vault_lock
    error_message = "볼트 잠금은 기본 꺼짐이어야 합니다."
  }
  assert {
    condition     = module.backup[0].settings.local_kms_key
    error_message = "중앙 backup 키가 없으면 이 계정에 백업 키를 만들어야 합니다."
  }
  assert {
    condition     = jsonencode(module.backup[0].settings.selection["daily"]) == jsonencode({ Backup-daily = "true", Site = "simple" })
    error_message = "대상 조건: ${jsonencode(module.backup[0].settings.selection["daily"])}"
  }
}

run "backup_disabled" {
  command = plan
  variables {
    enable_backup = false
  }
  assert {
    condition     = length(module.backup) == 0 && output.backup == null
    error_message = "enable_backup = false면 백업을 만들지 않아야 합니다."
  }
}

run "backup_invalid_cold_storage_rejected" {
  # 콜드 스토리지는 보관 일수 ≥ 이동 일수 + 90
  command = plan
  variables {
    backup_plans = { weekly = { schedule = "cron(0 3 ? * SUN *)", retention_days = 60, cold_storage_after_days = 30 } }
  }
  expect_failures = [var.backup_plans]
}

run "backup_protected_keeps_vault" {
  command = plan
  variables {
    deletion_protection = { backups = true }
  }
  assert {
    condition     = !module.backup[0].settings.force_destroy
    error_message = "backups 보호면 볼트 강제 삭제를 끄고 남은 백업을 보존해야 합니다."
  }
}


############################################################
# EC2 운영 Lambda (EBS 자동 증설, 주말 중지): 2026-12-04 03-compute에서 이동
############################################################
run "ec2_ops_off_by_default" {
  command = plan
  assert {
    condition     = output.ec2_ops == null && module.ec2_ops.status.ebs_grow == null && module.ec2_ops.contract.ebs_grow.enabled == false && module.ec2_ops.contract.weekend_stop.enabled == false
    error_message = "기본은 꺼짐: ${jsonencode(module.ec2_ops.contract)}"
  }
}

run "ec2_ops_lambdas_in_vpce_subnets" {
  # 켜면 Lambda 두 개가 VPC endpoint 서브넷에서 SG 하나를 같이 씀. 계약에 Lambda ARN·태그 키
  command = plan
  variables {
    ebs_auto_grow    = { enabled = true }
    ec2_weekend_stop = { enabled = true }
  }
  override_data {
    target = data.aws_ssm_parameter.bootstrap_kms[0]
    values = { insecure_value = "{\"key_arns\":{\"logs\":\"arn:aws:kms:ap-northeast-2:111111111111:key/logs\"}}" }
  }
  assert {
    condition     = output.ec2_ops.ebs_grow == "hw-iac-dev-an2-lbd-ebsgrow-01" && output.ec2_ops.weekend_stop.function_name == "hw-iac-dev-an2-lbd-wkstop-01"
    error_message = "Lambda: ${jsonencode(output.ec2_ops)}"
  }
  assert {
    condition     = module.ec2_ops.contract.ebs_grow.enabled && module.ec2_ops.contract.ebs_grow.tag_key == "EBS_AUTO_GROW" && module.ec2_ops.contract.ebs_grow.alarm_mark == "-ebsgrow-" && module.ec2_ops.contract.weekend_stop.tag_key == "WEEKEND_STOP_ENABLE"
    error_message = "계약: ${jsonencode(module.ec2_ops.contract)}"
  }
}

run "reject_ec2_ops_without_endpoints" {
  command = plan
  variables {
    ebs_auto_grow = { enabled = true }
  }
  override_data {
    target = data.aws_ssm_parameter.network["endpoints"]
    values = { insecure_value = "{\"ids\":{},\"gateway\":{},\"interface\":[\"logs\"],\"vpce_sg_id\":\"sg-vpce\"}" }
  }
  override_data {
    target = data.aws_ssm_parameter.bootstrap_kms[0]
    values = { insecure_value = "{\"key_arns\":{}}" }
  }
  expect_failures = [output.ec2_ops]
}

run "reject_ec2_ops_without_vpce_room" {
  # interface endpoint가 vpce 서브넷 용량을 다 쓰면 Lambda ENI 자리가 없음
  command = plan
  variables {
    ec2_weekend_stop = { enabled = true }
  }
  override_data {
    target = data.aws_ssm_parameter.network["endpoints"]
    values = { insecure_value = "{\"ids\":{},\"gateway\":{},\"interface\":[\"ssm\",\"ec2\",\"logs\",\"monitoring\"],\"vpce_sg_id\":\"sg-vpce\",\"vpce_capacity\":4,\"vpce_reserved_ips\":0}" }
  }
  override_data {
    target = data.aws_ssm_parameter.bootstrap_kms[0]
    values = { insecure_value = "{\"key_arns\":{}}" }
  }
  expect_failures = [output.ec2_ops]
}

run "no_parent_zone_lookup_without_certificate" {
  # 상위 존이 없는 폐쇄망 계정: enable_certificate = false면 상위 존을 찾지 않음
  command = plan
  variables {
    enable_certificate = false
  }
  assert {
    condition     = length(module.shared_common.validation_records) == 0
    error_message = "검증 레코드: ${jsonencode(module.shared_common.validation_records)}"
  }
}
