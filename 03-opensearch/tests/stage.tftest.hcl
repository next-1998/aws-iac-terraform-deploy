# 03-opensearch 단계 루트 검사 (plan만, mock provider). terraform.tfvars 값을 사용합니다.
# 01-network가 남긴 Parameter Store 값은 아래 override_data로 대신합니다.
mock_provider "aws" {
  mock_data "aws_caller_identity" {
    defaults = { account_id = "111111111111", arn = "arn:aws:sts::111111111111:assumed-role/role-terraform-iac/i-0" }
  }
  mock_data "aws_iam_session_context" {
    defaults = { issuer_arn = "arn:aws:iam::111111111111:role/role-terraform-iac" }
  }
  mock_data "aws_iam_policy_document" {
    defaults = { json = "{\"Version\":\"2012-10-17\",\"Statement\":[]}" }
  }
  mock_data "aws_partition" {
    defaults = { partition = "aws" }
  }
  mock_data "aws_region" {
    defaults = { region = "ap-northeast-2" }
  }
  mock_resource "aws_kms_key" {
    defaults = { arn = "arn:aws:kms:ap-northeast-2:111111111111:key/00000000-0000-0000-0000-000000000000" }
  }
  mock_resource "aws_opensearchserverless_collection" {
    defaults = {
      arn                 = "arn:aws:aoss:ap-northeast-2:111111111111:collection/abc123"
      collection_endpoint = "https://abc123.ap-northeast-2.aoss.amazonaws.com"
      dashboard_endpoint  = "https://abc123.ap-northeast-2.aoss.amazonaws.com/_dashboards"
    }
  }
}

override_data {
  target = data.aws_ssm_parameter.network["base"]
  values = { insecure_value = "{\"contract_version\":1,\"site\":\"simple\",\"layout_version\":\"v1\",\"vpc_id\":\"vpc-1\",\"vpc_name\":\"hw-iac-dev-an2-vpc-simple-01\",\"name_prefix\":\"hw-iac-dev-an2\",\"azs\":[\"ap-northeast-2a\",\"ap-northeast-2b\"],\"az_short\":{\"ap-northeast-2a\":\"a\",\"ap-northeast-2b\":\"b\"},\"vpc_cidrs\":[\"10.227.0.0/23\",\"100.64.0.0/16\"],\"primary_cidr\":\"10.227.0.0/23\",\"extra_routable\":[],\"internal_cidr\":\"100.64.0.0/16\",\"enable_public\":false,\"resource_tags\":{\"VpcName\":\"simple-vpc\"}}" }
}
override_data {
  target = data.aws_ssm_parameter.network["subnets"]
  values = { insecure_value = "{\"ids\":{\"vpce\":{\"ap-northeast-2a\":\"subnet-va\",\"ap-northeast-2b\":\"subnet-vb\"}},\"cidrs\":{},\"manual\":{}}" }
}
override_data {
  target = data.aws_ssm_parameter.network["endpoints"]
  values = { insecure_value = "{\"ids\":{},\"gateway\":{\"s3\":\"vpce-2\"},\"interface\":[\"ssm\",\"logs\"],\"vpce_sg_id\":\"sg-vpce\"}" }
}

run "nothing_by_default" {
  # tfvars 예시는 opensearch = null → 아무것도 만들지 않음, Parameter Store도 읽지 않음
  command = plan
  assert {
    condition     = length(module.opensearch) == 0 && length(module.contract) == 0 && output.opensearch == null
    error_message = "기본은 OpenSearch 없음"
  }
}

run "collection_defaults" {
  # 켜면: 컬렉션 이름 규칙, VPC endpoint는 01-network VPC endpoint 서브넷·공용 SG, 공개 차단, 보관 14일, 대기 복제본 끔(운영 모드 아님)
  command = plan
  variables {
    opensearch = { admin_role_arns = ["arn:aws:iam::111111111111:role/admin"] }
  }
  assert {
    condition     = module.opensearch[0].names.collection == "hw-iac-dev-an2-os-log-01" && module.opensearch[0].names.vpce == "hw-iac-dev-an2-vpce-aoss-01" && alltrue([for k, n in module.opensearch[0].names : length(n) <= 32]) && output.opensearch_name_check == 27
    error_message = "이름 규칙 (가장 긴 이름 27자)"
  }
  assert {
    condition     = module.opensearch[0].settings.vpce_subnet_ids == ["subnet-va", "subnet-vb"] && module.opensearch[0].settings.vpce_sg_id == "sg-vpce"
    error_message = "VPC endpoint는 VPC endpoint 서브넷·공용 SG"
  }
  assert {
    condition     = module.opensearch[0].settings.retention == "14d"
    error_message = "보관 기본 14일"
  }
  assert {
    condition     = module.opensearch[0].settings.standby_replicas == false && module.opensearch[0].settings.type == "TIMESERIES"
    error_message = "운영 모드가 아니면 대기 복제본 끔, time series"
  }
  assert {
    condition     = toset(module.opensearch[0].settings.admin_principals) == toset(["arn:aws:iam::111111111111:role/role-terraform-iac", "arn:aws:iam::111111111111:role/admin"])
    error_message = "관리자 = Terraform 실행 역할 + admin_role_arns"
  }
  assert {
    condition     = module.opensearch[0].settings.local_kms_key == true
    error_message = "기본은 이 계정에 OpenSearch 키를 만듦"
  }
}

run "operation_mode_standby" {
  command = plan
  variables {
    opensearch     = {}
    operation_mode = "enable"
  }
  assert {
    condition     = module.opensearch[0].settings.standby_replicas == true
    error_message = "운영 모드면 대기 복제본 켬"
  }
}

run "central_key" {
  command = plan
  variables {
    opensearch           = {}
    central_kms_key_arns = { opensearch = "arn:aws:kms:ap-northeast-2:222222222222:key/11111111-1111-1111-1111-111111111111" }
  }
  assert {
    condition     = module.opensearch[0].settings.local_kms_key == false && module.opensearch[0].settings.kms_key_arn == "arn:aws:kms:ap-northeast-2:222222222222:key/11111111-1111-1111-1111-111111111111"
    error_message = "중앙 키를 쓰면 키를 만들지 않음"
  }
}

run "name_too_long" {
  # 접두어가 길면 32자 한도에 걸림 → plan에서 막음
  command = plan
  variables {
    opensearch = { key = "abcdef" }
  }
  override_data {
    target = data.aws_ssm_parameter.network["base"]
    values = { insecure_value = "{\"site\":\"simple\",\"vpc_id\":\"vpc-1\",\"name_prefix\":\"company1-service1-prod-an2\",\"azs\":[\"ap-northeast-2a\",\"ap-northeast-2b\"],\"az_short\":{\"ap-northeast-2a\":\"a\",\"ap-northeast-2b\":\"b\"},\"resource_tags\":{}}" }
  }
  expect_failures = [output.opensearch_name_check]
}

run "no_vpce_sg" {
  # 01-network에 interface endpoint가 없어 공용 SG가 없으면 plan에서 막음
  command = plan
  variables {
    opensearch = {}
  }
  override_data {
    target = data.aws_ssm_parameter.network["endpoints"]
    values = { insecure_value = "{\"ids\":{},\"gateway\":{},\"interface\":[],\"vpce_sg_id\":null}" }
  }
  expect_failures = [output.opensearch_vpce_check]
}

run "no_vpce_room" {
  # vpce 서브넷이 interface endpoint로 꽉 차면(/28 = 11개에 11개) OpenSearch endpoint 자리가 없어 plan에서 막음 (2026-12-02 실계정에서 apply 실패한 경우)
  command = plan
  variables {
    opensearch = {}
  }
  override_data {
    target = data.aws_ssm_parameter.network["endpoints"]
    values = { insecure_value = "{\"ids\":{},\"gateway\":{},\"interface\":[\"ssm\",\"ssmmessages\",\"logs\",\"monitoring\",\"ec2\",\"elasticloadbalancing\",\"ecr.api\",\"ecr.dkr\",\"sts\",\"eks\",\"eks-auth\"],\"vpce_sg_id\":\"sg-vpce\",\"vpce_capacity\":11,\"vpce_reserved_ips\":0}" }
  }
  expect_failures = [output.opensearch_vpce_check]
}

run "vpce_room_ok_with_capacity" {
  # 자리가 있으면 통과 (/27 = 27개에 11개)
  command = plan
  variables {
    opensearch = {}
  }
  override_data {
    target = data.aws_ssm_parameter.network["endpoints"]
    values = { insecure_value = "{\"ids\":{},\"gateway\":{},\"interface\":[\"ssm\",\"ssmmessages\",\"logs\",\"monitoring\",\"ec2\",\"elasticloadbalancing\",\"ecr.api\",\"ecr.dkr\",\"sts\",\"eks\",\"eks-auth\"],\"vpce_sg_id\":\"sg-vpce\",\"vpce_capacity\":27,\"vpce_reserved_ips\":1}" }
  }
  assert {
    condition     = length(module.opensearch) == 1 && output.opensearch_vpce_check == true
    error_message = "자리가 있으면 만들어야 함"
  }
}
