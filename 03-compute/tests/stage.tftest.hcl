# 03-compute 단계 루트 검사 (plan만, mock provider). terraform.tfvars 값을 사용합니다.
# 01-network, 02-shared가 남긴 Parameter Store 값은 아래 override_data로 대신합니다.
mock_provider "aws" {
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
  target = data.aws_ssm_parameter.network["base"]
  values = { insecure_value = "{\"contract_version\":1,\"site\":\"simple\",\"layout_version\":\"v1\",\"vpc_id\":\"vpc-1\",\"vpc_name\":\"hw-iac-dev-an2-vpc-simple-01\",\"name_prefix\":\"hw-iac-dev-an2\",\"azs\":[\"ap-northeast-2a\",\"ap-northeast-2b\"],\"az_short\":{\"ap-northeast-2a\":\"a\",\"ap-northeast-2b\":\"b\"},\"vpc_cidrs\":[\"10.227.0.0/23\"],\"primary_cidr\":\"10.227.0.0/23\",\"extra_routable\":[],\"internal_cidr\":null,\"enable_public\":false,\"resource_tags\":{\"VpcName\":\"simple-vpc\"}}" }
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
  values = { insecure_value = "{\"ids\":{\"ssm\":\"vpce-1\",\"s3\":\"vpce-2\"},\"gateway\":{\"s3\":\"vpce-2\"},\"interface\":[\"ssm\",\"logs\",\"monitoring\"],\"vpce_sg_id\":\"sg-1\"}" }
}
override_data {
  target = data.aws_ssm_parameter.network["dns"]
  values = { insecure_value = "{\"zone_name\":\"simple.example.com\",\"private_zone_id\":\"ZPRIV\",\"public_zone_id\":null,\"parent_zone_id\":\"ZPARENT\"}" }
}
override_data {
  target = data.aws_ssm_parameter.bootstrap_logs[0]
  values = { insecure_value = "{\"bucket\":\"iac-logs-111111111111-ap-northeast-2\",\"bucket_arn\":\"arn:aws:s3:::iac-logs-111111111111-ap-northeast-2\"}" }
}
override_data {
  target = data.aws_ssm_parameter.shared
  values = { insecure_value = "{\"certificate_arn\":\"arn:aws:acm:ap-northeast-2:111111111111:certificate/mock\",\"alarm_topic_arn\":null,\"backup_tag_keys\":{\"daily\":\"Backup-daily\",\"monthly\":\"Backup-monthly\",\"pitr\":\"Backup-pitr\"}}" }
}
override_data {
  target = data.aws_ssm_parameter.bootstrap_kms
  values = { insecure_value = "{\"key_arns\":{\"ebs\":\"arn:aws:kms:ap-northeast-2:111111111111:key/ebs-mock\",\"logs\":\"arn:aws:kms:ap-northeast-2:111111111111:key/logs-mock\",\"s3\":\"arn:aws:kms:ap-northeast-2:111111111111:key/s3-mock\"},\"source\":{}}" }
}

# 예시 입력 (tfvars 방식, CSV 예시와 같은 내용): frontend 2대 + ALB + 자동 확장, backend 2대 + 디스크 + 연동 SG + 정책
variables {
  ec2_input = "tfvars"
  ec2_servers = {
    "frontend-1" = { purpose = "frontend", no = 1, ami = "ami-0123456789abcdef0", instance_type = "t3.medium", az = "a" }
    "frontend-2" = { purpose = "frontend", no = 2, ami = "ami-0123456789abcdef0", instance_type = "t3.medium", az = "b" }
    "backend-1"  = { purpose = "backend", no = 1, ami = "ami-0fedcba9876543210", az = "a", backup_plan = "daily" }
    "backend-2"  = { purpose = "backend", no = 2, ami = "ami-0fedcba9876543210", az = "b", weekend_stop = "FALSE" }
  }
  ec2_purposes = {
    "frontend" = { purpose = "frontend", alb = true, alb_record_name = "www", app_port = 8080, autoscale_max = 4 }
  }
  ec2_volumes = {
    "backend-1-1" = { purpose = "backend", server_no = 1, no = 1, device_name = "/dev/sdf", volume_size = 100, mount_point = "/data" }
    "backend-2-1" = { purpose = "backend", server_no = 2, no = 1, device_name = "/dev/sdf", volume_size = 100, mount_point = "/data" }
  }
  ec2_sg_rules = {
    "backend-app-1" = { purpose = "backend", sg = "app", no = 1, direction = "ingress", protocol = "tcp", from_port = 8080, to_port = 8080, source = "sg:frontend.app", description = "from frontend" }
    "backend-acc-1" = { purpose = "backend", sg = "acc", no = 1, direction = "ingress", protocol = "tcp", from_port = 8443, to_port = 8443, source = "cidr:10.50.0.0/16", description = "partner" }
  }
  ec2_policies = {
    "backend-1" = { purpose = "backend", no = 1, policy_arn = "arn:aws:iam::111111111111:policy/read-app-bucket" }
  }
}

run "reads_network_and_builds_resources" {
  command = plan
  assert {
    condition     = module.ec2_common.contract.logs_kms_key_arn == "arn:aws:kms:ap-northeast-2:111111111111:key/logs-mock"
    error_message = "logs 키: ${module.ec2_common.contract.logs_kms_key_arn}"
  }
  assert {
    condition     = local.network.base.vpc_id == "vpc-1" && local.access_log_bucket == "iac-logs-111111111111-ap-northeast-2"
    error_message = "network=${jsonencode(local.network.base)} log=${local.access_log_bucket}"
  }
  assert {
    condition     = keys(module.contract.names) == ["ec2"] && module.contract.names["ec2"] == "/iac/simple/03-compute/ec2"
    error_message = "03-compute 출력 경로가 다름: ${jsonencode(module.contract.names)}"
  }
}

run "servers_per_purpose" {
  # 용도마다 ec2-app 하나, 서버 이름 <np>-ec2-<용도>-<NN>-<AZ>, 용도 SG (app 항상, alb는 ALB 용도, acc는 acc 줄이 있는 용도)
  command = plan
  assert {
    condition     = toset(keys(module.ec2_app)) == toset(["backend", "frontend"])
    error_message = "용도: ${jsonencode(keys(module.ec2_app))}"
  }
  assert {
    condition     = output.servers["frontend"]["1"].name == "hw-iac-dev-an2-ec2-frontend-01-a" && output.servers["frontend"]["2"].name == "hw-iac-dev-an2-ec2-frontend-02-b" && output.servers["backend"]["2"].az == "ap-northeast-2b"
    error_message = "서버: ${jsonencode(output.servers)}"
  }
  assert {
    condition     = local.purpose_sgs == { backend = ["app", "acc"], frontend = ["app", "alb"] }
    error_message = "용도 SG: ${jsonencode(local.purpose_sgs)}"
  }
  assert {
    condition     = module.ec2_common.purpose_sg_names["backend.acc"] == "hw-iac-dev-an2-sg-backendacc-01" && module.ec2_common.purpose_sg_names["frontend.app"] == "hw-iac-dev-an2-sg-frontend-01" && module.ec2_common.purpose_sg_names["frontend.alb"] == "hw-iac-dev-an2-sg-frontendalb-01"
    error_message = "SG 이름이 규칙과 다름"
  }
  assert {
    # 기본 입력 기본값: t3.micro, 루트 30
    condition     = local.apps["backend"].servers["1"].instance_type == "t3.micro" && local.apps["backend"].servers["1"].root_volume_size == 30 && !local.apps["backend"].servers["2"].weekend_stop
    error_message = "기본값: ${jsonencode(local.apps["backend"].servers)}"
  }
  assert {
    condition     = output.subnets == { backend = "common", frontend = "common" }
    error_message = "서브넷 출처: ${jsonencode(output.subnets)}"
  }
}

run "alb_targets_all_servers" {
  # ALB: 대상 그룹에 그 용도 고정 서버 모두, 도메인 alb_record_name, 확장 서버 최초 이미지는 첫 서버
  command = plan
  assert {
    condition     = jsonencode(module.ec2_app["frontend"].alb.targets) == jsonencode(["app-01", "app-02"])
    error_message = "ALB 대상: ${jsonencode(module.ec2_app["frontend"].alb.targets)}"
  }
  assert {
    condition     = module.ec2_app["frontend"].alb.record_name == "www"
    error_message = "ALB 도메인: ${module.ec2_app["frontend"].alb.record_name}"
  }
  assert {
    condition     = module.ec2_app["backend"].alb == null
    error_message = "backend는 ALB 없음"
  }
  assert {
    condition     = module.ec2_app["frontend"].autoscale.image_server == "1" && module.ec2_app["frontend"].autoscale.initial_image && module.ec2_app["backend"].autoscale == null
    error_message = "자동 확장: ${jsonencode(module.ec2_app["frontend"].autoscale)}"
  }
  assert {
    # alb 인바운드 줄이 없으면 기본 대역 (내부용: VPC + 사내망), ALB → 서버는 app SG로
    condition     = contains(module.ec2_app["frontend"].sg_base_rules, "alb|ingress|tcp|443|443|cidr:10.0.0.0/8") && contains(module.ec2_app["frontend"].sg_base_rules, "alb|egress|tcp|8080|8080|sg:app")
    error_message = "ALB 기본 규칙: ${jsonencode(module.ec2_app["frontend"].sg_base_rules)}"
  }
}

run "alb_csv_rows_replace_default" {
  # alb 인바운드 줄이 있으면 기본 대역을 넣지 않음 (그 줄만)
  command = plan
  variables {
    ec2_sg_rules = {
      "frontend-alb-1" = { purpose = "frontend", sg = "alb", no = 1, direction = "ingress", protocol = "tcp", from_port = 443, to_port = 443, source = "cidr:10.10.0.0/16", description = "corp users" }
    }
  }
  assert {
    condition     = length([for s in module.ec2_app["frontend"].sg_base_rules : s if startswith(s, "alb|ingress")]) == 0 && length(module.ec2_app["frontend"].sg_rules.ingress) == 2
    error_message = "ALB 규칙: ${jsonencode(module.ec2_app["frontend"].sg_base_rules)}"
  }
}

run "volumes_and_policies" {
  command = plan
  assert {
    condition     = module.ec2_app["backend"].data_volumes["1-1"].name == "hw-iac-dev-an2-vol-backendsdf-01-a" && module.ec2_app["backend"].data_volumes["2-1"].name == "hw-iac-dev-an2-vol-backendsdf-02-b"
    error_message = "디스크: ${jsonencode(module.ec2_app["backend"].data_volumes)}"
  }
  assert {
    condition     = length(module.ec2_app["backend"].volume_mount) == 2
    error_message = "마운트 연결은 서버마다: ${jsonencode(module.ec2_app["backend"].volume_mount)}"
  }
  assert {
    condition     = local.apps["backend"].policy_arns == { "1" = "arn:aws:iam::111111111111:policy/read-app-bucket" }
    error_message = "정책: ${jsonencode(local.apps["backend"].policy_arns)}"
  }
}

run "csv_input_default_empty" {
  # 기본 ec2_input = csv: src/servers.csv(헤더만) → 서버 없음, tfvars 값은 경고만
  command = plan
  variables {
    ec2_input = "csv"
  }
  assert {
    condition     = length(module.ec2_app) == 0 && output.ec2_input_check.sources.servers == "03-compute/src/servers.csv"
    error_message = "csv 입력: ${jsonencode(output.ec2_input_check)}"
  }
  expect_failures = [check.ec2_input_ignored]
}

run "reject_bad_input" {
  command = plan
  variables {
    ec2_servers = {
      "x" = { purpose = "Front-end", no = 1, ami = "__AMI__" }
    }
    ec2_purposes = {}
    ec2_volumes  = {}
    ec2_sg_rules = {}
    ec2_policies = {}
  }
  expect_failures = [output.ec2_input_check]
}

run "reject_common_rule_in_stage_csv" {
  # 서버 관리 접근(common)은 deployment/ec2-common/src/sg_rules.csv (04-eks eksadm과 같이 씀)
  command = plan
  variables {
    ec2_sg_rules = {
      "c" = { purpose = "common", sg = "common", no = 1, direction = "ingress", protocol = "tcp", from_port = 22, to_port = 22, source = "pl:access_ctl", description = "ssh" }
    }
  }
  expect_failures = [output.ec2_input_check]
}

run "central_log_bucket_for_alb" {
  command = plan
  variables {
    central_log_bucket_arn = "arn:aws:s3:::central-logs"
  }
  assert {
    condition     = local.access_log_bucket == "central-logs"
    error_message = "log=${local.access_log_bucket}"
  }
}

run "ebs_auto_grow" {
  # 루트·데이터 디스크 자동 증설: 서버마다 알람, 늘어난 실제 크기는 유지 (줄이지 않음)
  command = plan
  override_data {
    target = data.aws_ssm_parameter.shared
    values = { insecure_value = "{\"certificate_arn\":\"arn:aws:acm:ap-northeast-2:111111111111:certificate/mock\",\"alarm_topic_arn\":null,\"backup_tag_keys\":{\"daily\":\"Backup-daily\"},\"ebs_grow\":{\"enabled\":true,\"lambda_arn\":\"arn:aws:lambda:ap-northeast-2:111111111111:function:hw-iac-dev-an2-lbd-ebsgrow-01\",\"tag_key\":\"EBS_AUTO_GROW\",\"alarm_mark\":\"-ebsgrow-\"},\"weekend_stop\":{\"enabled\":true,\"tag_key\":\"WEEKEND_STOP_ENABLE\"}}" }
  }
  variables {
    ec2_servers = {
      "backend-1" = { purpose = "backend", no = 1, ami = "ami-0fedcba9876543210", az = "a", root_auto_grow_max = 100 }
      "backend-2" = { purpose = "backend", no = 2, ami = "ami-0fedcba9876543210", az = "b" }
    }
    ec2_purposes = {}
    ec2_volumes = {
      "backend-2-1" = { purpose = "backend", server_no = 2, no = 1, device_name = "/dev/sdf", volume_size = 50, mount_point = "/data", auto_grow_max = 200 }
    }
    ec2_sg_rules = {}
  }
  override_data {
    target = module.ec2_app["backend"].data.aws_ebs_volumes.grow[0]
    values = { ids = ["vol-1"] }
  }
  override_data {
    target = module.ec2_app["backend"].data.aws_ebs_volume.grow["vol-1"]
    values = { size = 60, tags = { ResourceKey = "ec2_backend_02_data_sdf_vol" } }
  }
  assert {
    condition     = output.ebs_grow_check.used
    error_message = "증설 사용: ${jsonencode(output.ebs_grow_check)}"
  }
  assert {
    condition     = toset(module.ec2_app["backend"].auto_grow.alarms) == toset(["hw-iac-dev-an2-alm-backend-ebsgrow-01-root-01", "hw-iac-dev-an2-alm-backend-ebsgrow-02-sdf-01"])
    error_message = "알람: ${jsonencode(module.ec2_app["backend"].auto_grow.alarms)}"
  }
  assert {
    condition     = module.ec2_app["backend"].auto_grow.data_volume_size["2-1"] == 60 && module.ec2_app["backend"].auto_grow.root_volume_size["1"] == 30
    error_message = "크기: ${jsonencode(module.ec2_app["backend"].auto_grow)}"
  }
}

run "reject_auto_grow_without_lambda" {
  command = plan
  variables {
    ec2_servers = {
      "backend-1" = { purpose = "backend", no = 1, ami = "ami-0fedcba9876543210", root_auto_grow_max = 100 }
    }
    ec2_purposes = {}
    ec2_volumes  = {}
    ec2_sg_rules = {}
  }
  expect_failures = [output.ebs_grow_check]
}

run "key_pair_by_name" {
  command = plan
  variables {
    ec2_servers = {
      "frontend-1" = { purpose = "frontend", no = 1, ami = "ami-0123456789abcdef0", key_pair_name = "hw-iac-dev-an2-kp-web-01" }
      "frontend-2" = { purpose = "frontend", no = 2, ami = "ami-0123456789abcdef0", az = "b" }
      "backend-1"  = { purpose = "backend", no = 1, ami = "ami-0fedcba9876543210" }
    }
    ec2_volumes  = {}
    ec2_sg_rules = {}
    ec2_policies = {}
  }
  override_data {
    target = module.ec2_app["frontend"].data.aws_key_pair.this["hw-iac-dev-an2-kp-web-01"]
    values = { key_name = "hw-iac-dev-an2-kp-web-01" }
  }
  assert {
    condition     = module.ec2_app["frontend"].servers["1"].key_pair == "hw-iac-dev-an2-kp-web-01" && module.ec2_app["frontend"].servers["2"].key_pair == null
    error_message = "key pair: ${jsonencode(module.ec2_app["frontend"].servers)}"
  }
}

run "reject_unknown_backup_plan" {
  command = plan
  variables {
    ec2_servers = {
      "backend-1" = { purpose = "backend", no = 1, ami = "ami-0fedcba9876543210", backup_plan = "dayly" }
    }
    ec2_purposes = {}
    ec2_volumes  = {}
    ec2_sg_rules = {}
    ec2_policies = {}
  }
  expect_failures = [output.backup_plan_check]
}

run "ssh_port_default_no_user_data" {
  command = plan
  assert {
    condition     = module.ec2_common.contract.ssh_port == 22 && module.ec2_common.contract.ssh_user_data == null
    error_message = "기본 SSH: ${jsonencode([module.ec2_common.contract.ssh_port, module.ec2_common.contract.ssh_user_data])}"
  }
}

run "ssh_port_custom_user_data" {
  command = plan
  variables {
    ssh_port = 2222
  }
  assert {
    condition     = strcontains(module.ec2_common.contract.ssh_user_data, "PORT=2222") && strcontains(module.ec2_common.contract.ssh_user_data, "semanage port")
    error_message = "SSH user_data: ${coalesce(module.ec2_common.contract.ssh_user_data, "null")}"
  }
}

run "reject_well_known_ssh_port" {
  command = plan
  variables {
    ssh_port = 80
  }
  expect_failures = [var.ssh_port]
}

run "project_access_off_by_default" {
  # 기본 false: 공통 SG에 수행사 SSH 없음
  command = plan
  override_data {
    target = data.aws_ssm_parameter.network["routing"]
    values = { insecure_value = "{\"has_public\":false,\"has_tgw\":true,\"has_private_nat\":false,\"igw_id\":null,\"public_nat_ids\":{},\"private_nat_ids\":{},\"nat_public_ips\":[],\"tgw_id\":\"tgw-1\",\"corp_cidrs\":[\"10.0.0.0/8\"],\"peerings\":{},\"prefix_list_ids\":{\"access_ctl\":\"pl-1\",\"admin\":\"pl-a\",\"project_adm\":\"pl-pa\",\"project_dev\":\"pl-pd\"},\"prefix_list_max_entries\":{\"access_ctl\":5,\"admin\":5,\"project_adm\":5,\"project_dev\":5},\"access_lists\":{\"admin\":{\"id\":\"pl-a\",\"max_entries\":5,\"operation\":true},\"project_adm\":{\"id\":\"pl-pa\",\"max_entries\":5,\"operation\":false},\"project_dev\":{\"id\":\"pl-pd\",\"max_entries\":5,\"operation\":false}}}" }
  }
  assert {
    condition     = length([for k in keys(module.ec2_common.sg_rules.ingress) : k if startswith(k, "base|common|project")]) == 0
    error_message = "수행사 SSH가 기본으로 들어감: ${jsonencode(keys(module.ec2_common.sg_rules.ingress))}"
  }
}

run "project_access_true" {
  # true: 수행사 목록(project_adm, project_dev)만 공통 SG에 ssh_port로 (admin 같은 운영 목록은 CSV로)
  command = plan
  variables {
    project_access = true
    ssh_port       = 2222
  }
  override_data {
    target = data.aws_ssm_parameter.network["routing"]
    values = { insecure_value = "{\"has_public\":false,\"has_tgw\":true,\"has_private_nat\":false,\"igw_id\":null,\"public_nat_ids\":{},\"private_nat_ids\":{},\"nat_public_ips\":[],\"tgw_id\":\"tgw-1\",\"corp_cidrs\":[\"10.0.0.0/8\"],\"peerings\":{},\"prefix_list_ids\":{\"access_ctl\":\"pl-1\",\"admin\":\"pl-a\",\"project_adm\":\"pl-pa\",\"project_dev\":\"pl-pd\"},\"prefix_list_max_entries\":{\"access_ctl\":5,\"admin\":5,\"project_adm\":5,\"project_dev\":5},\"access_lists\":{\"admin\":{\"id\":\"pl-a\",\"max_entries\":5,\"operation\":true},\"project_adm\":{\"id\":\"pl-pa\",\"max_entries\":5,\"operation\":false},\"project_dev\":{\"id\":\"pl-pd\",\"max_entries\":5,\"operation\":false}}}" }
  }
  assert {
    condition     = toset([for k in keys(module.ec2_common.sg_rules.ingress) : k if startswith(k, "base|common|project")]) == toset(["base|common|project|project_adm", "base|common|project|project_dev"]) && module.ec2_common.sg_rules.ingress["base|common|project|project_adm"].from_port == 2222
    error_message = "수행사 SSH: ${jsonencode(module.ec2_common.sg_rules.ingress)}"
  }
}

run "project_access_dropped_in_operation_mode" {
  # 운영 모드면 켜도 수행사 목록이 빠짐
  command = plan
  variables {
    project_access = true
    operation_mode = "enable"
  }
  override_data {
    target = data.aws_ssm_parameter.network["routing"]
    values = { insecure_value = "{\"has_public\":false,\"has_tgw\":true,\"has_private_nat\":false,\"igw_id\":null,\"public_nat_ids\":{},\"private_nat_ids\":{},\"nat_public_ips\":[],\"tgw_id\":\"tgw-1\",\"corp_cidrs\":[\"10.0.0.0/8\"],\"peerings\":{},\"prefix_list_ids\":{\"access_ctl\":\"pl-1\",\"project_adm\":\"pl-pa\"},\"prefix_list_max_entries\":{\"access_ctl\":5,\"project_adm\":5},\"access_lists\":{\"project_adm\":{\"id\":\"pl-pa\",\"max_entries\":5,\"operation\":false}}}" }
  }
  assert {
    condition     = length([for k in keys(module.ec2_common.sg_rules.ingress) : k if startswith(k, "base|common|project")]) == 0
    error_message = "운영 모드인데 수행사 SSH: ${jsonencode(keys(module.ec2_common.sg_rules.ingress))}"
  }
}

run "purpose_subnet_tagged" {
  # 태그 Use-ec2-<용도> 서브넷이 모든 AZ에 있으면 그 용도는 그 서브넷
  command = plan
  override_data {
    target = module.ec2_app["backend"].module.subnet_use[0].data.aws_subnets.use["ap-northeast-2a"]
    values = { ids = ["subnet-bea"] }
  }
  override_data {
    target = module.ec2_app["backend"].module.subnet_use[0].data.aws_subnets.use["ap-northeast-2b"]
    values = { ids = ["subnet-beb"] }
  }
  assert {
    condition     = output.subnets == { backend = "purpose", frontend = "common" } && module.ec2_app["backend"].subnet.ids["ap-northeast-2b"] == "subnet-beb"
    error_message = "용도 서브넷: ${jsonencode(output.subnets)}"
  }
}
