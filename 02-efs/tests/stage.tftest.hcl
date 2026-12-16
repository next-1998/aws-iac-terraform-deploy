# 02-efs 단계 루트 검사 (plan만, mock provider). terraform.tfvars 값을 사용합니다.
# 01-network가 남긴 Parameter Store 값은 아래 override_data로 대신합니다.
variables {
  # 사이트 src/efs*.csv를 읽지 않음 (CSV를 넣은 사이트에서도 결과가 같게). CSV 검사 run은 값을 직접 넣음
  efs_csv = ""
}

mock_provider "aws" {
  # 02-shared 값 (check 블록 안 조회: 백업 플랜 이름). 01-network 값은 아래 override_data가 우선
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

run "no_efs_by_default" {
  # tfvars 예시는 주석(efs = {}) → 아무것도 만들지 않음
  command = plan
  assert {
    condition     = length(module.efs) == 0 && length(module.efs_common) == 0 && output.efs_placement_check == null
    error_message = "기본은 EFS 없음"
  }
}

run "efs_in_tagged_subnet" {
  # 태그 Use-efs 서브넷(내부 대역)이 AZ마다 있으면 자기 서브넷을 만들지 않고 그 서브넷에 마운트 + Access-efs 대역 허용
  command = plan
  override_data {
    target = module.efs_common[0].module.subnet_use.data.aws_subnets.use["ap-northeast-2a"]
    values = { ids = ["subnet-da"] }
  }
  override_data {
    target = module.efs_common[0].module.subnet_use.data.aws_subnets.use["ap-northeast-2b"]
    values = { ids = ["subnet-db"] }
  }
  override_data {
    target = module.efs_common[0].module.subnet_use.data.aws_subnet.use["ap-northeast-2a"]
    values = { cidr_block = "100.64.255.0/27", tags = { Name = "hw-iac-dev-an2-sbn-data-01-a" } }
  }
  override_data {
    target = module.efs_common[0].module.subnet_use.data.aws_subnet.use["ap-northeast-2b"]
    values = { cidr_block = "100.64.255.32/27", tags = { Name = "hw-iac-dev-an2-sbn-data-01-b" } }
  }
  override_data {
    target = module.efs_common[0].data.aws_subnets.access_efs
    values = { ids = ["subnet-ec2a"] }
  }
  override_data {
    target = module.efs_common[0].data.aws_subnet.access_efs
    values = { cidr_block = "10.227.0.128/26" }
  }
  variables {
    efs_placement = "internal"
    efs           = { app = { project_access = false } }
  }
  assert {
    condition = (
      module.efs["app"].settings.name == "hw-iac-dev-an2-efs-app-01" && module.efs["app"].settings.sg_name == "hw-iac-dev-an2-sg-efsapp-01" &&
      module.efs["app"].settings.transition_to_ia == "AFTER_30_DAYS" &&
      jsonencode(module.efs["app"].settings.backup_tags) == jsonencode({ Backup-daily = "true" }) &&
      jsonencode(module.efs["app"].settings.mount_azs) == jsonencode(["ap-northeast-2a", "ap-northeast-2b"]) &&
      jsonencode(module.efs["app"].settings.allowed_cidrs) == jsonencode(["10.227.0.128/26"]) &&
      module.efs_common[0].contract.use_tagged == true && length(module.efs_common[0].placement_issues) == 0
    )
    error_message = "태그 서브넷 EFS: ${jsonencode(module.efs["app"].settings)}"
  }
}

run "efs_internal_auto_subnet" {
  # 태그 Use-efs 서브넷이 없으면 내부 대역 고정 칸(01-network가 계산)에 EFS 자기 서브넷
  command = plan
  override_data {
    target = data.aws_ssm_parameter.network["subnets"]
    values = { insecure_value = "{\"ids\":{\"edge\":{\"ap-northeast-2a\":\"subnet-ea\",\"ap-northeast-2b\":\"subnet-eb\"},\"vpce\":{\"ap-northeast-2a\":\"subnet-va\",\"ap-northeast-2b\":\"subnet-vb\"},\"transit\":{\"ap-northeast-2a\":\"subnet-ta\",\"ap-northeast-2b\":\"subnet-tb\"},\"public\":{}},\"cidrs\":{\"edge\":{\"ap-northeast-2a\":\"10.227.0.0/26\",\"ap-northeast-2b\":\"10.227.1.0/26\"},\"vpce\":{\"ap-northeast-2a\":\"10.227.0.64/27\",\"ap-northeast-2b\":\"10.227.1.64/27\"},\"transit\":{\"ap-northeast-2a\":\"10.227.0.96/28\",\"ap-northeast-2b\":\"10.227.1.96/28\"},\"ec2\":{\"ap-northeast-2a\":\"10.227.0.128/26\",\"ap-northeast-2b\":\"10.227.1.128/26\"},\"db\":{\"ap-northeast-2a\":\"10.227.0.192/27\",\"ap-northeast-2b\":\"10.227.1.192/27\"},\"public\":{\"ap-northeast-2a\":\"10.227.0.224/27\",\"ap-northeast-2b\":\"10.227.1.224/27\"}},\"eks_placement\":null,\"eks_cidrs\":{},\"manual\":{},\"internal\":{\"db\":{\"ap-northeast-2a\":\"100.64.48.0/26\",\"ap-northeast-2b\":\"100.64.49.0/26\"},\"efs\":{\"ap-northeast-2a\":\"100.64.48.64/26\",\"ap-northeast-2b\":\"100.64.49.64/26\"}}}" }
  }
  variables {
    efs_placement = "internal"
    efs           = { app = { project_access = false, ia_days = 0, backup = false, allowed_cidrs = ["10.10.0.0/16"] } }
  }
  assert {
    condition = (
      module.efs_common[0].contract.use_tagged == false &&
      jsonencode(module.efs_common[0].contract.mount_cidrs) == jsonencode({ "ap-northeast-2a" = "100.64.48.64/26", "ap-northeast-2b" = "100.64.49.64/26" }) &&
      module.efs["app"].settings.transition_to_ia == null && length(module.efs["app"].settings.backup_tags) == 0 &&
      contains(module.efs["app"].settings.allowed_cidrs, "10.10.0.0/16")
    )
    error_message = "내부 대역 자동 EFS: ${jsonencode(module.efs_common[0].contract.mount_cidrs)}"
  }
}

run "reject_efs_routable_without_tag" {
  # routable로 협의했는데 Use-efs 태그 서브넷이 없어 내부 대역 자동 칸으로 잡힘 → plan에서 막힘
  command = plan
  override_data {
    target = data.aws_ssm_parameter.network["subnets"]
    values = { insecure_value = "{\"ids\":{\"edge\":{\"ap-northeast-2a\":\"subnet-ea\",\"ap-northeast-2b\":\"subnet-eb\"},\"vpce\":{\"ap-northeast-2a\":\"subnet-va\",\"ap-northeast-2b\":\"subnet-vb\"},\"transit\":{\"ap-northeast-2a\":\"subnet-ta\",\"ap-northeast-2b\":\"subnet-tb\"},\"public\":{}},\"cidrs\":{\"edge\":{\"ap-northeast-2a\":\"10.227.0.0/26\",\"ap-northeast-2b\":\"10.227.1.0/26\"},\"vpce\":{\"ap-northeast-2a\":\"10.227.0.64/27\",\"ap-northeast-2b\":\"10.227.1.64/27\"},\"transit\":{\"ap-northeast-2a\":\"10.227.0.96/28\",\"ap-northeast-2b\":\"10.227.1.96/28\"},\"ec2\":{\"ap-northeast-2a\":\"10.227.0.128/26\",\"ap-northeast-2b\":\"10.227.1.128/26\"},\"db\":{\"ap-northeast-2a\":\"10.227.0.192/27\",\"ap-northeast-2b\":\"10.227.1.192/27\"},\"public\":{\"ap-northeast-2a\":\"10.227.0.224/27\",\"ap-northeast-2b\":\"10.227.1.224/27\"}},\"eks_placement\":null,\"eks_cidrs\":{},\"manual\":{},\"internal\":{\"db\":{\"ap-northeast-2a\":\"100.64.48.0/26\",\"ap-northeast-2b\":\"100.64.49.0/26\"},\"efs\":{\"ap-northeast-2a\":\"100.64.48.64/26\",\"ap-northeast-2b\":\"100.64.49.64/26\"}}}" }
  }
  variables {
    efs_placement = "routable"
    efs           = { app = { project_access = false, allowed_cidrs = ["10.10.0.0/16"] } }
  }
  expect_failures = [output.efs_placement_check]
}

run "reject_efs_without_subnet" {
  # 태그 Use-efs 서브넷도 없고 내부 대역(01-network internal)도 없음
  command = plan
  variables {
    efs_placement = "internal"
    efs           = { app = { project_access = false, allowed_cidrs = ["10.10.0.0/16"] } }
  }
  expect_failures = [output.efs_subnet_check]
}

run "reject_bad_ia_days" {
  command = plan
  variables {
    efs_placement = "internal"
    efs           = { app = { project_access = false, ia_days = 45 } }
  }
  expect_failures = [var.efs]
}

run "reject_efs_without_project_access" {
  # 수행자 접근 여부(project_access)는 필수 협의값
  command = plan
  variables {
    efs_placement = "internal"
    efs           = { app = { allowed_cidrs = ["10.10.0.0/16"] } }
  }
  expect_failures = [output.project_access_check, output.efs_subnet_check]
}

run "csv_creates_efs" {
  # CSV만으로 EFS 생성 (BOM·Windows 줄바꿈 허용). 빈칸은 tfvars 기본값
  command = plan
  override_data {
    target = module.efs_common[0].data.aws_subnets.access_efs
    values = { ids = ["subnet-ec2a"] }
  }
  override_data {
    target = module.efs_common[0].data.aws_subnet.access_efs
    values = { cidr_block = "10.227.0.128/26" }
  }
  override_data {
    target = data.aws_ssm_parameter.network["subnets"]
    values = { insecure_value = "{\"ids\":{\"edge\":{\"ap-northeast-2a\":\"subnet-ea\",\"ap-northeast-2b\":\"subnet-eb\"},\"vpce\":{\"ap-northeast-2a\":\"subnet-va\",\"ap-northeast-2b\":\"subnet-vb\"},\"transit\":{\"ap-northeast-2a\":\"subnet-ta\",\"ap-northeast-2b\":\"subnet-tb\"},\"public\":{}},\"cidrs\":{\"edge\":{\"ap-northeast-2a\":\"10.227.0.0/26\",\"ap-northeast-2b\":\"10.227.1.0/26\"},\"vpce\":{\"ap-northeast-2a\":\"10.227.0.64/27\",\"ap-northeast-2b\":\"10.227.1.64/27\"},\"transit\":{\"ap-northeast-2a\":\"10.227.0.96/28\",\"ap-northeast-2b\":\"10.227.1.96/28\"},\"ec2\":{\"ap-northeast-2a\":\"10.227.0.128/26\",\"ap-northeast-2b\":\"10.227.1.128/26\"},\"db\":{\"ap-northeast-2a\":\"10.227.0.192/27\",\"ap-northeast-2b\":\"10.227.1.192/27\"},\"public\":{\"ap-northeast-2a\":\"10.227.0.224/27\",\"ap-northeast-2b\":\"10.227.1.224/27\"}},\"eks_placement\":null,\"eks_cidrs\":{},\"manual\":{},\"internal\":{\"db\":{\"ap-northeast-2a\":\"100.64.48.0/26\",\"ap-northeast-2b\":\"100.64.49.0/26\"},\"efs\":{\"ap-northeast-2a\":\"100.64.48.64/26\",\"ap-northeast-2b\":\"100.64.49.64/26\"}}}" }
  }
  variables {
    efs_placement = "internal"
    efs_csv       = "﻿no,name,ia_days,backup,performance_mode,throughput_mode,project_access,memo\r\n1,app,,,,,false,업무\r\n2,share,0,false,,bursting,TRUE,임시\r\n"
  }
  assert {
    condition = (
      jsonencode(output.efs_csv_check) == jsonencode(["app", "share"]) &&
      module.efs["app"].settings.transition_to_ia == "AFTER_30_DAYS" && length(module.efs["app"].settings.backup_tags) == 1 &&
      module.efs["share"].settings.transition_to_ia == null && length(module.efs["share"].settings.backup_tags) == 0 &&
      jsonencode(output.project_access_check) == jsonencode({ app = false, share = true })
    )
    error_message = "CSV EFS: ${jsonencode(output.efs_csv_check)} ${jsonencode(output.project_access_check)}"
  }
}

run "reject_bad_efs_csv_rows" {
  command = plan
  variables {
    efs_placement = "internal"
    efs           = { dup = { project_access = false } }
    efs_csv       = "no,name,ia_days,throughput_mode,project_access\n1,a,45,,false\n1,b,,provisioned,false\n3,c,,,\n4,dup,,,false\n"
  }
  expect_failures = [output.efs_csv_check, output.efs_subnet_check, check.efs_access]
}

run "efs_csv_example_file_valid" {
  # src/efs.example.csv 예제가 형식에 맞는지 (복사해서 쓰는 예제라 항상 통과해야 함)
  command = plan
  override_data {
    target = module.efs_common[0].data.aws_subnets.access_efs
    values = { ids = ["subnet-ec2a"] }
  }
  override_data {
    target = module.efs_common[0].data.aws_subnet.access_efs
    values = { cidr_block = "10.227.0.128/26" }
  }
  override_data {
    target = data.aws_ssm_parameter.network["subnets"]
    values = { insecure_value = "{\"ids\":{\"edge\":{\"ap-northeast-2a\":\"subnet-ea\",\"ap-northeast-2b\":\"subnet-eb\"},\"vpce\":{\"ap-northeast-2a\":\"subnet-va\",\"ap-northeast-2b\":\"subnet-vb\"},\"transit\":{\"ap-northeast-2a\":\"subnet-ta\",\"ap-northeast-2b\":\"subnet-tb\"},\"public\":{}},\"cidrs\":{\"edge\":{\"ap-northeast-2a\":\"10.227.0.0/26\",\"ap-northeast-2b\":\"10.227.1.0/26\"},\"vpce\":{\"ap-northeast-2a\":\"10.227.0.64/27\",\"ap-northeast-2b\":\"10.227.1.64/27\"},\"transit\":{\"ap-northeast-2a\":\"10.227.0.96/28\",\"ap-northeast-2b\":\"10.227.1.96/28\"},\"ec2\":{\"ap-northeast-2a\":\"10.227.0.128/26\",\"ap-northeast-2b\":\"10.227.1.128/26\"},\"db\":{\"ap-northeast-2a\":\"10.227.0.192/27\",\"ap-northeast-2b\":\"10.227.1.192/27\"},\"public\":{\"ap-northeast-2a\":\"10.227.0.224/27\",\"ap-northeast-2b\":\"10.227.1.224/27\"}},\"eks_placement\":null,\"eks_cidrs\":{},\"manual\":{},\"internal\":{\"db\":{\"ap-northeast-2a\":\"100.64.48.0/26\",\"ap-northeast-2b\":\"100.64.49.0/26\"},\"efs\":{\"ap-northeast-2a\":\"100.64.48.64/26\",\"ap-northeast-2b\":\"100.64.49.64/26\"}}}" }
  }
  variables {
    efs_placement = "internal"
    efs_csv       = file("src/efs.example.csv")
  }
  assert {
    condition     = jsonencode(output.efs_csv_check) == jsonencode(["app", "share"])
    error_message = "예제 CSV: ${jsonencode(output.efs_csv_check)}"
  }
}

run "csv_efs_matches_tfvars_defaults" {
  # 빈칸만 있는 CSV EFS와 기본값만 쓴 tfvars EFS는 같은 설정 (CSV 기본값이 variables.tf와 어긋나면 실패)
  command = plan
  override_data {
    target = module.efs_common[0].data.aws_subnets.access_efs
    values = { ids = ["subnet-ec2a"] }
  }
  override_data {
    target = module.efs_common[0].data.aws_subnet.access_efs
    values = { cidr_block = "10.227.0.128/26" }
  }
  override_data {
    target = data.aws_ssm_parameter.network["subnets"]
    values = { insecure_value = "{\"ids\":{\"edge\":{\"ap-northeast-2a\":\"subnet-ea\",\"ap-northeast-2b\":\"subnet-eb\"},\"vpce\":{\"ap-northeast-2a\":\"subnet-va\",\"ap-northeast-2b\":\"subnet-vb\"},\"transit\":{\"ap-northeast-2a\":\"subnet-ta\",\"ap-northeast-2b\":\"subnet-tb\"},\"public\":{}},\"cidrs\":{\"edge\":{\"ap-northeast-2a\":\"10.227.0.0/26\",\"ap-northeast-2b\":\"10.227.1.0/26\"},\"vpce\":{\"ap-northeast-2a\":\"10.227.0.64/27\",\"ap-northeast-2b\":\"10.227.1.64/27\"},\"transit\":{\"ap-northeast-2a\":\"10.227.0.96/28\",\"ap-northeast-2b\":\"10.227.1.96/28\"},\"ec2\":{\"ap-northeast-2a\":\"10.227.0.128/26\",\"ap-northeast-2b\":\"10.227.1.128/26\"},\"db\":{\"ap-northeast-2a\":\"10.227.0.192/27\",\"ap-northeast-2b\":\"10.227.1.192/27\"},\"public\":{\"ap-northeast-2a\":\"10.227.0.224/27\",\"ap-northeast-2b\":\"10.227.1.224/27\"}},\"eks_placement\":null,\"eks_cidrs\":{},\"manual\":{},\"internal\":{\"db\":{\"ap-northeast-2a\":\"100.64.48.0/26\",\"ap-northeast-2b\":\"100.64.49.0/26\"},\"efs\":{\"ap-northeast-2a\":\"100.64.48.64/26\",\"ap-northeast-2b\":\"100.64.49.64/26\"}}}" }
  }
  variables {
    efs_placement = "internal"
    efs           = { tfv = { project_access = false } }
    efs_csv       = "no,name,project_access\n1,csv,false\n"
  }
  assert {
    condition = (
      jsonencode({ for k, v in module.efs["tfv"].settings : k => v if !contains(["name", "sg_name"], k) }) ==
      jsonencode({ for k, v in module.efs["csv"].settings : k => v if !contains(["name", "sg_name"], k) })
    )
    error_message = "tfvars ${jsonencode(module.efs["tfv"].settings)} / CSV ${jsonencode(module.efs["csv"].settings)}"
  }
}
