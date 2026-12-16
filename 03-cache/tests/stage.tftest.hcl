# 03-cache 단계 루트 검사 (plan만, mock provider). terraform.tfvars 값을 사용합니다.
# 01-network가 남긴 Parameter Store 값은 아래 override_data로 대신합니다.
variables {
  # 사이트 src/caches*.csv를 읽지 않음 (CSV를 넣은 사이트에서도 결과가 같게). CSV 검사 run은 값을 직접 넣음
  caches_csv = ""
}

mock_provider "aws" {
  # 02-shared 값 (알림 토픽 없음, 00-bootstrap logs 키 없음). 01-network 값은 아래 override_data가 우선
  mock_data "aws_ssm_parameter" {
    defaults = { insecure_value = "{\"backup_tag_keys\":{\"daily\":\"Backup-daily\",\"monthly\":\"Backup-monthly\",\"pitr\":\"Backup-pitr\"}}" }
  }
  mock_data "aws_iam_policy_document" {
    defaults = { json = "{\"Version\":\"2012-10-17\",\"Statement\":[]}" }
  }
  mock_resource "aws_lb" {
    defaults = { arn = "arn:aws:elasticloadbalancing:ap-northeast-2:111111111111:loadbalancer/app/mock/0123456789abcdef" }
  }
  mock_resource "aws_lb_target_group" {
    defaults = { arn = "arn:aws:elasticloadbalancing:ap-northeast-2:111111111111:targetgroup/mock/0123456789abcdef" }
  }
  mock_data "aws_partition" {
    defaults = { partition = "aws" }
  }
  mock_data "aws_region" {
    defaults = { region = "ap-northeast-2" }
  }
  mock_data "aws_caller_identity" {
    defaults = { account_id = "111111111111" }
  }
}

override_data {
  target = data.aws_ssm_parameter.network["subnets"]
  values = { insecure_value = "{\"ids\":{\"edge\":{\"ap-northeast-2a\":\"subnet-ea\",\"ap-northeast-2b\":\"subnet-eb\"},\"vpce\":{\"ap-northeast-2a\":\"subnet-va\",\"ap-northeast-2b\":\"subnet-vb\"},\"transit\":{\"ap-northeast-2a\":\"subnet-ta\",\"ap-northeast-2b\":\"subnet-tb\"},\"public\":{}},\"cidrs\":{\"edge\":{\"ap-northeast-2a\":\"10.227.0.0/26\",\"ap-northeast-2b\":\"10.227.1.0/26\"},\"vpce\":{\"ap-northeast-2a\":\"10.227.0.64/27\",\"ap-northeast-2b\":\"10.227.1.64/27\"},\"transit\":{\"ap-northeast-2a\":\"10.227.0.96/28\",\"ap-northeast-2b\":\"10.227.1.96/28\"},\"ec2\":{\"ap-northeast-2a\":\"10.227.0.128/26\",\"ap-northeast-2b\":\"10.227.1.128/26\"},\"db\":{\"ap-northeast-2a\":\"10.227.0.192/27\",\"ap-northeast-2b\":\"10.227.1.192/27\"},\"public\":{\"ap-northeast-2a\":\"10.227.0.224/27\",\"ap-northeast-2b\":\"10.227.1.224/27\"}},\"eks_placement\":null,\"eks_cidrs\":{},\"manual\":{}}" }
}
override_data {
  target = data.aws_ssm_parameter.network["routing"]
  values = { insecure_value = "{\"has_public\":false,\"has_tgw\":true,\"has_private_nat\":false,\"igw_id\":null,\"public_nat_ids\":{},\"private_nat_ids\":{},\"nat_public_ips\":[],\"tgw_id\":\"tgw-1\",\"corp_cidrs\":[\"10.0.0.0/8\"],\"peerings\":{},\"prefix_list_ids\":{\"access_ctl\":\"pl-1\"}}" }
}
override_data {
  target = data.aws_ssm_parameter.network["endpoints"]
  values = { insecure_value = "{\"ids\":{},\"gateway\":{\"s3\":\"vpce-2\"},\"interface\":[\"ssm\",\"logs\",\"monitoring\",\"ec2\",\"elasticloadbalancing\"],\"vpce_sg_id\":\"sg-1\"}" }
}

# 내부 대역을 쓰는 VPC (base 묶음의 internal_cidr만 다름)
override_data {
  target = data.aws_ssm_parameter.network["base"]
  values = { insecure_value = "{\"contract_version\":1,\"site\":\"simple\",\"layout_version\":\"v1\",\"vpc_id\":\"vpc-1\",\"vpc_name\":\"hw-iac-dev-an2-vpc-simple-01\",\"name_prefix\":\"hw-iac-dev-an2\",\"azs\":[\"ap-northeast-2a\",\"ap-northeast-2b\"],\"az_short\":{\"ap-northeast-2a\":\"a\",\"ap-northeast-2b\":\"b\"},\"vpc_cidrs\":[\"10.227.0.0/23\",\"100.64.0.0/16\"],\"primary_cidr\":\"10.227.0.0/23\",\"extra_routable\":[],\"internal_cidr\":\"100.64.0.0/16\",\"enable_public\":false,\"resource_tags\":{\"VpcName\":\"simple-vpc\"}}" }
}

run "no_cache_by_default" {
  # tfvars 예시는 주석(cache = {}) → 아무것도 만들지 않음
  command = plan
  assert {
    condition     = length(module.cache) == 0 && length(module.cache_common) == 0 && output.cache_placement_check == null
    error_message = "기본은 캐시 없음"
  }
}

run "cache_in_tagged_subnet" {
  # 태그 Use-cache 서브넷(내부 대역)이 AZ마다 있으면 자기 서브넷을 만들지 않고 그 서브넷 + Access-cache 대역 허용
  command = plan
  override_data {
    target = module.cache_common[0].module.subnet_use.data.aws_subnets.use["ap-northeast-2a"]
    values = { ids = ["subnet-da"] }
  }
  override_data {
    target = module.cache_common[0].module.subnet_use.data.aws_subnets.use["ap-northeast-2b"]
    values = { ids = ["subnet-db"] }
  }
  override_data {
    target = module.cache_common[0].module.subnet_use.data.aws_subnet.use["ap-northeast-2a"]
    values = { cidr_block = "100.64.255.0/27", tags = { Name = "hw-iac-dev-an2-sbn-data-01-a" } }
  }
  override_data {
    target = module.cache_common[0].module.subnet_use.data.aws_subnet.use["ap-northeast-2b"]
    values = { cidr_block = "100.64.255.32/27", tags = { Name = "hw-iac-dev-an2-sbn-data-01-b" } }
  }
  override_data {
    target = module.cache_common[0].data.aws_subnets.access_cache
    values = { ids = ["subnet-ec2a"] }
  }
  override_data {
    target = module.cache_common[0].data.aws_subnet.access_cache
    values = { cidr_block = "10.227.0.128/26" }
  }
  variables {
    cache_placement = "internal"
    cache           = { session = { project_access = false } }
  }
  assert {
    condition = (
      module.cache["session"].settings.name == "hw-iac-dev-an2-cache-session-01" &&
      module.cache["session"].settings.sg_name == "hw-iac-dev-an2-sg-cachesession-01" &&
      module.cache["session"].settings.parameter_group_name == "hw-iac-dev-an2-cache-pagrp-vk8-session-01" &&
      module.cache["session"].settings.family == "valkey8" &&
      jsonencode(module.cache["session"].settings.log_groups) == jsonencode(["/hw-iac-dev-an2-vpc-simple-01/cache/hw-iac-dev-an2-cache-session-01/slow-log", "/hw-iac-dev-an2-vpc-simple-01/cache/hw-iac-dev-an2-cache-session-01/engine-log"]) &&
      jsonencode(module.cache["session"].settings.allowed_cidrs) == jsonencode(["10.227.0.128/26"]) &&
      module.cache["session"].settings.snapshot_retention == 0 &&
      module.cache_common[0].contract.use_tagged == true && length(module.cache_common[0].placement_issues) == 0
    )
    error_message = "태그 서브넷 캐시: ${jsonencode(module.cache["session"].settings)}"
  }
  assert {
    # 운영 모드가 아니면 복제본 0 → 노드 하나의 경보 3개 (연결 수는 값을 정하지 않아 없음)
    condition     = jsonencode(module.cache["session"].settings.alarm_names) == jsonencode(["hw-iac-dev-an2-alm-cachesession001-cpu-01", "hw-iac-dev-an2-alm-cachesession001-evictions-01", "hw-iac-dev-an2-alm-cachesession001-memory-01"])
    error_message = "경보: ${jsonencode(module.cache["session"].settings.alarm_names)}"
  }
}

run "cache_internal_auto_subnet" {
  # 태그 Use-cache 서브넷이 없으면 내부 대역 cache 칸(01-network가 계산)에 자기 서브넷. 운영 모드면 복제본 1, 백업은 자체 스냅샷
  command = plan
  override_data {
    target = data.aws_ssm_parameter.network["subnets"]
    values = { insecure_value = "{\"ids\":{\"edge\":{\"ap-northeast-2a\":\"subnet-ea\",\"ap-northeast-2b\":\"subnet-eb\"},\"vpce\":{\"ap-northeast-2a\":\"subnet-va\",\"ap-northeast-2b\":\"subnet-vb\"},\"transit\":{\"ap-northeast-2a\":\"subnet-ta\",\"ap-northeast-2b\":\"subnet-tb\"},\"public\":{}},\"cidrs\":{\"edge\":{\"ap-northeast-2a\":\"10.227.0.0/26\",\"ap-northeast-2b\":\"10.227.1.0/26\"},\"vpce\":{\"ap-northeast-2a\":\"10.227.0.64/27\",\"ap-northeast-2b\":\"10.227.1.64/27\"},\"transit\":{\"ap-northeast-2a\":\"10.227.0.96/28\",\"ap-northeast-2b\":\"10.227.1.96/28\"},\"ec2\":{\"ap-northeast-2a\":\"10.227.0.128/26\",\"ap-northeast-2b\":\"10.227.1.128/26\"},\"db\":{\"ap-northeast-2a\":\"10.227.0.192/27\",\"ap-northeast-2b\":\"10.227.1.192/27\"},\"public\":{\"ap-northeast-2a\":\"10.227.0.224/27\",\"ap-northeast-2b\":\"10.227.1.224/27\"}},\"eks_placement\":null,\"eks_cidrs\":{},\"manual\":{},\"internal\":{\"db\":{\"ap-northeast-2a\":\"100.64.48.0/26\",\"ap-northeast-2b\":\"100.64.49.0/26\"},\"efs\":{\"ap-northeast-2a\":\"100.64.48.64/26\",\"ap-northeast-2b\":\"100.64.49.64/26\"},\"cache\":{\"ap-northeast-2a\":\"100.64.48.128/26\",\"ap-northeast-2b\":\"100.64.49.128/26\"}}}" }
  }
  variables {
    cache_placement = "internal"
    operation_mode  = "enable"
    cache           = { session = { project_access = false, engine = "redis", backup = true, backup_retention_days = 3, allowed_cidrs = ["10.10.0.0/16"] } }
    cache_alarms    = { connections = 500 }
  }
  assert {
    condition = (
      module.cache_common[0].contract.use_tagged == false &&
      jsonencode(module.cache_common[0].contract.subnet_cidrs) == jsonencode({ "ap-northeast-2a" = "100.64.48.128/26", "ap-northeast-2b" = "100.64.49.128/26" }) &&
      module.cache["session"].settings.family == "redis7" && module.cache["session"].settings.snapshot_retention == 3 &&
      contains(module.cache["session"].settings.allowed_cidrs, "10.10.0.0/16") &&
      length(module.cache["session"].settings.alarm_names) == 8 &&
      contains(module.cache["session"].settings.alarm_names, "hw-iac-dev-an2-alm-cachesession002-connections-01")
    )
    error_message = "내부 대역 자동 캐시: ${jsonencode(module.cache_common[0].contract.subnet_cidrs)} ${jsonencode(module.cache["session"].settings)}"
  }
}

run "reject_cache_routable_without_tag" {
  # routable로 협의했는데 Use-cache 태그 서브넷이 없어 내부 대역 자동 칸으로 잡힘 → plan에서 막힘
  command = plan
  override_data {
    target = data.aws_ssm_parameter.network["subnets"]
    values = { insecure_value = "{\"ids\":{\"edge\":{\"ap-northeast-2a\":\"subnet-ea\",\"ap-northeast-2b\":\"subnet-eb\"},\"vpce\":{\"ap-northeast-2a\":\"subnet-va\",\"ap-northeast-2b\":\"subnet-vb\"},\"transit\":{\"ap-northeast-2a\":\"subnet-ta\",\"ap-northeast-2b\":\"subnet-tb\"},\"public\":{}},\"cidrs\":{\"edge\":{\"ap-northeast-2a\":\"10.227.0.0/26\",\"ap-northeast-2b\":\"10.227.1.0/26\"},\"vpce\":{\"ap-northeast-2a\":\"10.227.0.64/27\",\"ap-northeast-2b\":\"10.227.1.64/27\"},\"transit\":{\"ap-northeast-2a\":\"10.227.0.96/28\",\"ap-northeast-2b\":\"10.227.1.96/28\"},\"ec2\":{\"ap-northeast-2a\":\"10.227.0.128/26\",\"ap-northeast-2b\":\"10.227.1.128/26\"},\"db\":{\"ap-northeast-2a\":\"10.227.0.192/27\",\"ap-northeast-2b\":\"10.227.1.192/27\"},\"public\":{\"ap-northeast-2a\":\"10.227.0.224/27\",\"ap-northeast-2b\":\"10.227.1.224/27\"}},\"eks_placement\":null,\"eks_cidrs\":{},\"manual\":{},\"internal\":{\"db\":{\"ap-northeast-2a\":\"100.64.48.0/26\",\"ap-northeast-2b\":\"100.64.49.0/26\"},\"efs\":{\"ap-northeast-2a\":\"100.64.48.64/26\",\"ap-northeast-2b\":\"100.64.49.64/26\"},\"cache\":{\"ap-northeast-2a\":\"100.64.48.128/26\",\"ap-northeast-2b\":\"100.64.49.128/26\"}}}" }
  }
  variables {
    cache_placement = "routable"
    cache           = { session = { project_access = false, allowed_cidrs = ["10.10.0.0/16"] } }
  }
  expect_failures = [output.cache_placement_check]
}

run "reject_cache_without_subnet" {
  # 태그 Use-cache 서브넷도 없고 내부 대역 cache 칸도 없음
  command = plan
  variables {
    cache_placement = "internal"
    cache           = { session = { project_access = false, allowed_cidrs = ["10.10.0.0/16"] } }
  }
  expect_failures = [output.cache_subnet_check]
}

run "reject_bad_engine" {
  command = plan
  variables {
    cache_placement = "internal"
    cache           = { session = { project_access = false, engine = "memcached" } }
  }
  expect_failures = [var.cache]
}

run "reject_bad_window" {
  command = plan
  variables {
    cache_placement = "internal"
    cache_windows   = { maintenance = "sunday 03:00" }
  }
  expect_failures = [var.cache_windows]
}

run "access_lists_in_sg" {
  # 01-network 접근자 목록(admin, developer, project_adm, project_dev)을 SG 기본 규칙으로 허용. 운영 모드가 아니면 project 포함
  command = plan
  override_data {
    target = data.aws_ssm_parameter.network["routing"]
    values = { insecure_value = "{\"has_public\":false,\"has_tgw\":false,\"has_private_nat\":false,\"igw_id\":null,\"public_nat_ids\":{},\"private_nat_ids\":{},\"nat_public_ips\":[],\"tgw_id\":null,\"corp_cidrs\":[],\"peerings\":{},\"prefix_list_ids\":{\"admin\":\"pl-a\",\"developer\":\"pl-d\",\"project_adm\":\"pl-pa\",\"project_dev\":\"pl-pd\"},\"prefix_list_max_entries\":{\"admin\":5,\"developer\":5,\"project_adm\":5,\"project_dev\":5},\"access_lists\":{\"admin\":{\"id\":\"pl-a\",\"max_entries\":5,\"operation\":true},\"developer\":{\"id\":\"pl-d\",\"max_entries\":5,\"operation\":true},\"project_adm\":{\"id\":\"pl-pa\",\"max_entries\":5,\"operation\":false},\"project_dev\":{\"id\":\"pl-pd\",\"max_entries\":5,\"operation\":false}}}" }
  }
  override_data {
    target = data.aws_ssm_parameter.network["subnets"]
    values = { insecure_value = "{\"ids\":{\"edge\":{\"ap-northeast-2a\":\"subnet-ea\",\"ap-northeast-2b\":\"subnet-eb\"},\"vpce\":{\"ap-northeast-2a\":\"subnet-va\",\"ap-northeast-2b\":\"subnet-vb\"},\"transit\":{\"ap-northeast-2a\":\"subnet-ta\",\"ap-northeast-2b\":\"subnet-tb\"},\"public\":{}},\"cidrs\":{\"edge\":{\"ap-northeast-2a\":\"10.227.0.0/26\",\"ap-northeast-2b\":\"10.227.1.0/26\"},\"vpce\":{\"ap-northeast-2a\":\"10.227.0.64/27\",\"ap-northeast-2b\":\"10.227.1.64/27\"},\"transit\":{\"ap-northeast-2a\":\"10.227.0.96/28\",\"ap-northeast-2b\":\"10.227.1.96/28\"},\"ec2\":{\"ap-northeast-2a\":\"10.227.0.128/26\",\"ap-northeast-2b\":\"10.227.1.128/26\"},\"db\":{\"ap-northeast-2a\":\"10.227.0.192/27\",\"ap-northeast-2b\":\"10.227.1.192/27\"},\"public\":{\"ap-northeast-2a\":\"10.227.0.224/27\",\"ap-northeast-2b\":\"10.227.1.224/27\"}},\"eks_placement\":null,\"eks_cidrs\":{},\"manual\":{},\"internal\":{\"db\":{\"ap-northeast-2a\":\"100.64.48.0/26\",\"ap-northeast-2b\":\"100.64.49.0/26\"},\"efs\":{\"ap-northeast-2a\":\"100.64.48.64/26\",\"ap-northeast-2b\":\"100.64.49.64/26\"},\"cache\":{\"ap-northeast-2a\":\"100.64.48.128/26\",\"ap-northeast-2b\":\"100.64.49.128/26\"}}}" }
  }
  variables {
    cache_placement = "internal"
    cache           = { session = { project_access = true, allowed_cidrs = ["10.10.0.0/16"] } }
  }
  assert {
    condition     = jsonencode(module.cache["session"].settings.access_lists) == jsonencode(["admin", "developer", "project_adm", "project_dev"]) && module.cache["session"].settings.access_sg_name == "hw-iac-dev-an2-sg-cachesessionacc-01" && module.cache["session"].access_sg_check == 20
    error_message = "접근자 목록: ${jsonencode([module.cache["session"].settings.access_lists, module.cache["session"].settings.access_sg_name, module.cache["session"].access_sg_check])}"
  }
}

run "access_lists_operation_drops_project_lists" {
  # 운영 모드(operation_mode = "enable")면 operation = false 목록(project_adm, project_dev)은 SG에서 뺌
  command = plan
  override_data {
    target = data.aws_ssm_parameter.network["routing"]
    values = { insecure_value = "{\"has_public\":false,\"has_tgw\":false,\"has_private_nat\":false,\"igw_id\":null,\"public_nat_ids\":{},\"private_nat_ids\":{},\"nat_public_ips\":[],\"tgw_id\":null,\"corp_cidrs\":[],\"peerings\":{},\"prefix_list_ids\":{\"admin\":\"pl-a\",\"developer\":\"pl-d\",\"project_adm\":\"pl-pa\",\"project_dev\":\"pl-pd\"},\"prefix_list_max_entries\":{\"admin\":5,\"developer\":5,\"project_adm\":5,\"project_dev\":5},\"access_lists\":{\"admin\":{\"id\":\"pl-a\",\"max_entries\":5,\"operation\":true},\"developer\":{\"id\":\"pl-d\",\"max_entries\":5,\"operation\":true},\"project_adm\":{\"id\":\"pl-pa\",\"max_entries\":5,\"operation\":false},\"project_dev\":{\"id\":\"pl-pd\",\"max_entries\":5,\"operation\":false}}}" }
  }
  override_data {
    target = data.aws_ssm_parameter.network["subnets"]
    values = { insecure_value = "{\"ids\":{\"edge\":{\"ap-northeast-2a\":\"subnet-ea\",\"ap-northeast-2b\":\"subnet-eb\"},\"vpce\":{\"ap-northeast-2a\":\"subnet-va\",\"ap-northeast-2b\":\"subnet-vb\"},\"transit\":{\"ap-northeast-2a\":\"subnet-ta\",\"ap-northeast-2b\":\"subnet-tb\"},\"public\":{}},\"cidrs\":{\"edge\":{\"ap-northeast-2a\":\"10.227.0.0/26\",\"ap-northeast-2b\":\"10.227.1.0/26\"},\"vpce\":{\"ap-northeast-2a\":\"10.227.0.64/27\",\"ap-northeast-2b\":\"10.227.1.64/27\"},\"transit\":{\"ap-northeast-2a\":\"10.227.0.96/28\",\"ap-northeast-2b\":\"10.227.1.96/28\"},\"ec2\":{\"ap-northeast-2a\":\"10.227.0.128/26\",\"ap-northeast-2b\":\"10.227.1.128/26\"},\"db\":{\"ap-northeast-2a\":\"10.227.0.192/27\",\"ap-northeast-2b\":\"10.227.1.192/27\"},\"public\":{\"ap-northeast-2a\":\"10.227.0.224/27\",\"ap-northeast-2b\":\"10.227.1.224/27\"}},\"eks_placement\":null,\"eks_cidrs\":{},\"manual\":{},\"internal\":{\"db\":{\"ap-northeast-2a\":\"100.64.48.0/26\",\"ap-northeast-2b\":\"100.64.49.0/26\"},\"efs\":{\"ap-northeast-2a\":\"100.64.48.64/26\",\"ap-northeast-2b\":\"100.64.49.64/26\"},\"cache\":{\"ap-northeast-2a\":\"100.64.48.128/26\",\"ap-northeast-2b\":\"100.64.49.128/26\"}}}" }
  }
  variables {
    cache_placement = "internal"
    operation_mode  = "enable"
    cache           = { session = { project_access = false, allowed_cidrs = ["10.10.0.0/16"] } }
  }
  assert {
    condition     = jsonencode(module.cache["session"].settings.access_lists) == jsonencode(["admin", "developer"])
    error_message = "운영 모드 접근자 목록: ${jsonencode(module.cache["session"].settings.access_lists)}"
  }
}

run "access_lists_without_project" {
  # project_access = false면 수행자 목록(project_adm, project_dev)은 붙이지 않음 (admin, developer만)
  command = plan
  override_data {
    target = data.aws_ssm_parameter.network["routing"]
    values = { insecure_value = "{\"has_public\":false,\"has_tgw\":false,\"has_private_nat\":false,\"igw_id\":null,\"public_nat_ids\":{},\"private_nat_ids\":{},\"nat_public_ips\":[],\"tgw_id\":null,\"corp_cidrs\":[],\"peerings\":{},\"prefix_list_ids\":{\"admin\":\"pl-a\",\"developer\":\"pl-d\",\"project_adm\":\"pl-pa\",\"project_dev\":\"pl-pd\"},\"prefix_list_max_entries\":{\"admin\":5,\"developer\":5,\"project_adm\":5,\"project_dev\":5},\"access_lists\":{\"admin\":{\"id\":\"pl-a\",\"max_entries\":5,\"operation\":true},\"developer\":{\"id\":\"pl-d\",\"max_entries\":5,\"operation\":true},\"project_adm\":{\"id\":\"pl-pa\",\"max_entries\":5,\"operation\":false},\"project_dev\":{\"id\":\"pl-pd\",\"max_entries\":5,\"operation\":false}}}" }
  }
  override_data {
    target = data.aws_ssm_parameter.network["subnets"]
    values = { insecure_value = "{\"ids\":{\"edge\":{\"ap-northeast-2a\":\"subnet-ea\",\"ap-northeast-2b\":\"subnet-eb\"},\"vpce\":{\"ap-northeast-2a\":\"subnet-va\",\"ap-northeast-2b\":\"subnet-vb\"},\"transit\":{\"ap-northeast-2a\":\"subnet-ta\",\"ap-northeast-2b\":\"subnet-tb\"},\"public\":{}},\"cidrs\":{\"edge\":{\"ap-northeast-2a\":\"10.227.0.0/26\",\"ap-northeast-2b\":\"10.227.1.0/26\"},\"vpce\":{\"ap-northeast-2a\":\"10.227.0.64/27\",\"ap-northeast-2b\":\"10.227.1.64/27\"},\"transit\":{\"ap-northeast-2a\":\"10.227.0.96/28\",\"ap-northeast-2b\":\"10.227.1.96/28\"},\"ec2\":{\"ap-northeast-2a\":\"10.227.0.128/26\",\"ap-northeast-2b\":\"10.227.1.128/26\"},\"db\":{\"ap-northeast-2a\":\"10.227.0.192/27\",\"ap-northeast-2b\":\"10.227.1.192/27\"},\"public\":{\"ap-northeast-2a\":\"10.227.0.224/27\",\"ap-northeast-2b\":\"10.227.1.224/27\"}},\"eks_placement\":null,\"eks_cidrs\":{},\"manual\":{},\"internal\":{\"db\":{\"ap-northeast-2a\":\"100.64.48.0/26\",\"ap-northeast-2b\":\"100.64.49.0/26\"},\"efs\":{\"ap-northeast-2a\":\"100.64.48.64/26\",\"ap-northeast-2b\":\"100.64.49.64/26\"},\"cache\":{\"ap-northeast-2a\":\"100.64.48.128/26\",\"ap-northeast-2b\":\"100.64.49.128/26\"}}}" }
  }
  variables {
    cache_placement = "internal"
    cache           = { session = { project_access = false, allowed_cidrs = ["10.10.0.0/16"] } }
  }
  assert {
    condition     = jsonencode(module.cache["session"].settings.access_lists) == jsonencode(["admin", "developer"]) && module.cache["session"].access_sg_check == 10
    error_message = "접근자 목록: ${jsonencode([module.cache["session"].settings.access_lists, module.cache["session"].settings.access_sg_name, module.cache["session"].access_sg_check])}"
  }
}

run "reject_cache_without_project_access" {
  # 수행자 접근 여부(project_access)는 필수 협의값
  command = plan
  variables {
    cache_placement = "internal"
    cache           = { session = { allowed_cidrs = ["10.10.0.0/16"] } }
  }
  expect_failures = [output.project_access_check, output.cache_subnet_check]
}

run "csv_creates_caches" {
  # CSV만으로 캐시 생성 (BOM·Windows 줄바꿈 허용). 빈칸은 tfvars 기본값
  command = plan
  override_data {
    target = module.cache_common[0].data.aws_subnets.access_cache
    values = { ids = ["subnet-ec2a"] }
  }
  override_data {
    target = module.cache_common[0].data.aws_subnet.access_cache
    values = { cidr_block = "10.227.0.128/26" }
  }
  override_data {
    target = data.aws_ssm_parameter.network["subnets"]
    values = { insecure_value = "{\"ids\":{\"edge\":{\"ap-northeast-2a\":\"subnet-ea\",\"ap-northeast-2b\":\"subnet-eb\"},\"vpce\":{\"ap-northeast-2a\":\"subnet-va\",\"ap-northeast-2b\":\"subnet-vb\"},\"transit\":{\"ap-northeast-2a\":\"subnet-ta\",\"ap-northeast-2b\":\"subnet-tb\"},\"public\":{}},\"cidrs\":{\"edge\":{\"ap-northeast-2a\":\"10.227.0.0/26\",\"ap-northeast-2b\":\"10.227.1.0/26\"},\"vpce\":{\"ap-northeast-2a\":\"10.227.0.64/27\",\"ap-northeast-2b\":\"10.227.1.64/27\"},\"transit\":{\"ap-northeast-2a\":\"10.227.0.96/28\",\"ap-northeast-2b\":\"10.227.1.96/28\"},\"ec2\":{\"ap-northeast-2a\":\"10.227.0.128/26\",\"ap-northeast-2b\":\"10.227.1.128/26\"},\"db\":{\"ap-northeast-2a\":\"10.227.0.192/27\",\"ap-northeast-2b\":\"10.227.1.192/27\"},\"public\":{\"ap-northeast-2a\":\"10.227.0.224/27\",\"ap-northeast-2b\":\"10.227.1.224/27\"}},\"eks_placement\":null,\"eks_cidrs\":{},\"manual\":{},\"internal\":{\"db\":{\"ap-northeast-2a\":\"100.64.48.0/26\",\"ap-northeast-2b\":\"100.64.49.0/26\"},\"efs\":{\"ap-northeast-2a\":\"100.64.48.64/26\",\"ap-northeast-2b\":\"100.64.49.64/26\"},\"cache\":{\"ap-northeast-2a\":\"100.64.48.128/26\",\"ap-northeast-2b\":\"100.64.49.128/26\"}}}" }
  }
  variables {
    cache_placement = "internal"
    caches_csv      = "﻿no,name,engine,engine_version,node_type,replicas,backup,backup_retention_days,project_access,memo\r\n1,session,,,,,true,,false,세션\r\n2,queue,redis,7.1,cache.t4g.small,1,false,,TRUE,큐\r\n"
  }
  assert {
    condition = (
      jsonencode(output.caches_csv_check) == jsonencode(["queue", "session"]) &&
      module.cache["session"].settings.family == "valkey8" && module.cache["session"].settings.snapshot_retention == 7 &&
      module.cache["queue"].settings.family == "redis7" && length(module.cache["queue"].settings.alarm_names) == 6 &&
      jsonencode(output.project_access_check) == jsonencode({ queue = true, session = false })
    )
    error_message = "CSV 캐시: ${jsonencode(output.caches_csv_check)} ${jsonencode(output.project_access_check)}"
  }
}

run "reject_bad_cache_csv_rows" {
  command = plan
  variables {
    cache_placement = "internal"
    cache           = { dup = { project_access = false } }
    caches_csv      = "no,name,engine,replicas,backup_retention_days,project_access\n1,a,memcached,,,false\n1,b,valkey,9,,false\n3,c,,,40,\n4,dup,,,,false\n"
  }
  expect_failures = [output.caches_csv_check, output.cache_subnet_check, check.cache_access]
}

run "cache_csv_example_file_valid" {
  # src/caches.example.csv 예제가 형식에 맞는지 (복사해서 쓰는 예제라 항상 통과해야 함)
  command = plan
  override_data {
    target = module.cache_common[0].data.aws_subnets.access_cache
    values = { ids = ["subnet-ec2a"] }
  }
  override_data {
    target = module.cache_common[0].data.aws_subnet.access_cache
    values = { cidr_block = "10.227.0.128/26" }
  }
  override_data {
    target = data.aws_ssm_parameter.network["subnets"]
    values = { insecure_value = "{\"ids\":{\"edge\":{\"ap-northeast-2a\":\"subnet-ea\",\"ap-northeast-2b\":\"subnet-eb\"},\"vpce\":{\"ap-northeast-2a\":\"subnet-va\",\"ap-northeast-2b\":\"subnet-vb\"},\"transit\":{\"ap-northeast-2a\":\"subnet-ta\",\"ap-northeast-2b\":\"subnet-tb\"},\"public\":{}},\"cidrs\":{\"edge\":{\"ap-northeast-2a\":\"10.227.0.0/26\",\"ap-northeast-2b\":\"10.227.1.0/26\"},\"vpce\":{\"ap-northeast-2a\":\"10.227.0.64/27\",\"ap-northeast-2b\":\"10.227.1.64/27\"},\"transit\":{\"ap-northeast-2a\":\"10.227.0.96/28\",\"ap-northeast-2b\":\"10.227.1.96/28\"},\"ec2\":{\"ap-northeast-2a\":\"10.227.0.128/26\",\"ap-northeast-2b\":\"10.227.1.128/26\"},\"db\":{\"ap-northeast-2a\":\"10.227.0.192/27\",\"ap-northeast-2b\":\"10.227.1.192/27\"},\"public\":{\"ap-northeast-2a\":\"10.227.0.224/27\",\"ap-northeast-2b\":\"10.227.1.224/27\"}},\"eks_placement\":null,\"eks_cidrs\":{},\"manual\":{},\"internal\":{\"db\":{\"ap-northeast-2a\":\"100.64.48.0/26\",\"ap-northeast-2b\":\"100.64.49.0/26\"},\"efs\":{\"ap-northeast-2a\":\"100.64.48.64/26\",\"ap-northeast-2b\":\"100.64.49.64/26\"},\"cache\":{\"ap-northeast-2a\":\"100.64.48.128/26\",\"ap-northeast-2b\":\"100.64.49.128/26\"}}}" }
  }
  variables {
    cache_placement = "internal"
    caches_csv      = file("src/caches.example.csv")
  }
  assert {
    condition     = jsonencode(output.caches_csv_check) == jsonencode(["queue", "session"])
    error_message = "예제 CSV: ${jsonencode(output.caches_csv_check)}"
  }
}

run "csv_cache_matches_tfvars_defaults" {
  # 빈칸만 있는 CSV 캐시와 기본값만 쓴 tfvars 캐시는 같은 설정 (CSV 기본값이 variables.tf와 어긋나면 실패)
  command = plan
  override_data {
    target = module.cache_common[0].data.aws_subnets.access_cache
    values = { ids = ["subnet-ec2a"] }
  }
  override_data {
    target = module.cache_common[0].data.aws_subnet.access_cache
    values = { cidr_block = "10.227.0.128/26" }
  }
  override_data {
    target = data.aws_ssm_parameter.network["subnets"]
    values = { insecure_value = "{\"ids\":{\"edge\":{\"ap-northeast-2a\":\"subnet-ea\",\"ap-northeast-2b\":\"subnet-eb\"},\"vpce\":{\"ap-northeast-2a\":\"subnet-va\",\"ap-northeast-2b\":\"subnet-vb\"},\"transit\":{\"ap-northeast-2a\":\"subnet-ta\",\"ap-northeast-2b\":\"subnet-tb\"},\"public\":{}},\"cidrs\":{\"edge\":{\"ap-northeast-2a\":\"10.227.0.0/26\",\"ap-northeast-2b\":\"10.227.1.0/26\"},\"vpce\":{\"ap-northeast-2a\":\"10.227.0.64/27\",\"ap-northeast-2b\":\"10.227.1.64/27\"},\"transit\":{\"ap-northeast-2a\":\"10.227.0.96/28\",\"ap-northeast-2b\":\"10.227.1.96/28\"},\"ec2\":{\"ap-northeast-2a\":\"10.227.0.128/26\",\"ap-northeast-2b\":\"10.227.1.128/26\"},\"db\":{\"ap-northeast-2a\":\"10.227.0.192/27\",\"ap-northeast-2b\":\"10.227.1.192/27\"},\"public\":{\"ap-northeast-2a\":\"10.227.0.224/27\",\"ap-northeast-2b\":\"10.227.1.224/27\"}},\"eks_placement\":null,\"eks_cidrs\":{},\"manual\":{},\"internal\":{\"db\":{\"ap-northeast-2a\":\"100.64.48.0/26\",\"ap-northeast-2b\":\"100.64.49.0/26\"},\"efs\":{\"ap-northeast-2a\":\"100.64.48.64/26\",\"ap-northeast-2b\":\"100.64.49.64/26\"},\"cache\":{\"ap-northeast-2a\":\"100.64.48.128/26\",\"ap-northeast-2b\":\"100.64.49.128/26\"}}}" }
  }
  variables {
    cache_placement = "internal"
    cache           = { tfv = { project_access = false } }
    caches_csv      = "no,name,project_access\n1,csv,false\n"
  }
  assert {
    condition = (
      jsonencode({ for k, v in module.cache["tfv"].settings : k => v if !contains(["name", "sg_name", "parameter_group_name", "log_groups", "alarm_names", "access_sg_name"], k) }) ==
      jsonencode({ for k, v in module.cache["csv"].settings : k => v if !contains(["name", "sg_name", "parameter_group_name", "log_groups", "alarm_names", "access_sg_name"], k) }) &&
      module.cache["tfv"].cache.engine == module.cache["csv"].cache.engine
    )
    error_message = "tfvars ${jsonencode(module.cache["tfv"].settings)} / CSV ${jsonencode(module.cache["csv"].settings)}"
  }
}
