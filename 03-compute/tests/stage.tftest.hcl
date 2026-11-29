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

run "reads_network_and_builds_resources" {
  command = plan
  assert {
    # 로그 그룹 암호화 키는 00-bootstrap logs 키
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

run "reject_placeholder_ami" {
  command = plan
  variables {
    was = { project_access = false, ami = "__AMI__" }
  }
  expect_failures = [var.was]
}

run "ebs_auto_grow" {
  # 루트·데이터 볼륨 자동 증설: 증설 Lambda 생성, 볼륨마다 알람, 늘어난 실제 크기는 유지 (줄이지 않음)
  command = plan
  variables {
    was = {
      ami            = "ami-0123456789abcdef0"
      project_access = false
      root_auto_grow = { max_size = 100 }
      ebs_volumes    = [{ device_name = "/dev/sdf", volume_size = 50, mount_point = "/data", auto_grow = { max_size = 200 } }]
    }
  }
  override_data {
    target = data.aws_ssm_parameter.network["endpoints"]
    values = { insecure_value = "{\"ids\":{},\"gateway\":{\"s3\":\"vpce-2\"},\"interface\":[\"ssm\",\"logs\",\"monitoring\",\"ec2\"],\"vpce_sg_id\":\"sg-1\"}" }
  }
  # 데이터 볼륨이 자동으로 60 GiB로 늘어난 상태
  override_data {
    target = module.ec2_was[0].data.aws_ebs_volumes.grow[0]
    values = { ids = ["vol-1"] }
  }
  override_data {
    target = module.ec2_was[0].data.aws_ebs_volume.grow["vol-1"]
    values = { size = 60, tags = { ResourceKey = "ec2_was_data_sdf_vol" } }
  }
  assert {
    condition     = module.ec2_common.ebs_grow == "hw-iac-dev-an2-lbd-ebsgrow-01"
    error_message = "증설 Lambda: ${jsonencode(module.ec2_common.ebs_grow)}"
  }
  assert {
    condition     = toset(module.ec2_was[0].auto_grow.alarms) == toset(["hw-iac-dev-an2-alm-was-ebsgrow-root-01", "hw-iac-dev-an2-alm-was-ebsgrow-sdf-01"])
    error_message = "알람: ${jsonencode(module.ec2_was[0].auto_grow.alarms)}"
  }
  assert {
    condition     = module.ec2_was[0].auto_grow.data_volume_size["/dev/sdf"] == 60 && module.ec2_was[0].auto_grow.root_volume_size == 30
    error_message = "크기: ${jsonencode(module.ec2_was[0].auto_grow)}"
  }
}

run "ebs_auto_grow_off_by_default" {
  command = plan
  assert {
    condition     = module.ec2_common.ebs_grow == null && length(module.ec2_was[0].auto_grow.alarms) == 0
    error_message = "기본은 자동 증설 꺼짐이어야 합니다."
  }
}


run "key_pair_by_name" {
  # 미리 만든 key pair를 이름으로 지정 (WAS만), webide는 key pair 없음
  command = plan
  variables {
    was = { project_access = false, ami = "ami-0123456789abcdef0", key_pair_name = "hw-iac-dev-an2-kp-was-01", autoscale = { enabled = true } }
  }
  override_data {
    target = module.ec2_was[0].data.aws_key_pair.this[0]
    values = { key_name = "hw-iac-dev-an2-kp-was-01" }
  }
  assert {
    condition     = module.ec2_was[0].key_pair == "hw-iac-dev-an2-kp-was-01" && module.ec2_webide[0].key_pair == null
    error_message = "key pair: ${jsonencode([module.ec2_was[0].key_pair, module.ec2_webide[0].key_pair])}"
  }
}

run "reject_unknown_backup_plan" {
  command = plan
  variables {
    was = { project_access = false, ami = "ami-0123456789abcdef0", backup_plans = ["dayly"] }
  }
  expect_failures = [output.backup_plan_check]
}

run "ssh_port_default_no_user_data" {
  # 기본 22: SSH 설정 스크립트를 넣지 않음 (기존 서버·자동 확장 launch template이 바뀌지 않게)
  command = plan
  variables {
    was = { project_access = false, ami = "ami-0123456789abcdef0" }
  }
  assert {
    condition     = module.ec2_common.contract.ssh_port == 22 && module.ec2_common.contract.ssh_user_data == null
    error_message = "기본 SSH: ${jsonencode([module.ec2_common.contract.ssh_port, module.ec2_common.contract.ssh_user_data])}"
  }
}

run "ssh_port_custom_user_data" {
  # 포트를 바꾸면 처음 만들 때 실행할 user_data에 sshd 포트 설정이 들어감
  command = plan
  variables {
    ssh_port = 2222
    was      = { project_access = false, ami = "ami-0123456789abcdef0" }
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
    was      = { project_access = false, ami = "ami-0123456789abcdef0" }
  }
  expect_failures = [var.ssh_port]
}


run "reject_server_without_project_access" {
  command = plan
  variables {
    was = { ami = "ami-0123456789abcdef0" }
  }
  expect_failures = [output.project_access_check]
}

run "access_sg_project_false" {
  # EC2 용도마다 접근자 SG <접두어>-sg-<용도>acc-01 (SSH 포트). project_access = false → 목록 크기 합 10
  command = plan
  override_data {
    target = data.aws_ssm_parameter.network["routing"]
    values = { insecure_value = "{\"has_public\":false,\"has_tgw\":true,\"has_private_nat\":false,\"igw_id\":null,\"public_nat_ids\":{},\"private_nat_ids\":{},\"nat_public_ips\":[],\"tgw_id\":\"tgw-1\",\"corp_cidrs\":[\"10.0.0.0/8\"],\"peerings\":{},\"prefix_list_ids\":{\"access_ctl\":\"pl-1\",\"admin\":\"pl-a\",\"developer\":\"pl-d\",\"project_adm\":\"pl-pa\",\"project_dev\":\"pl-pd\"},\"prefix_list_max_entries\":{\"access_ctl\":5,\"admin\":5,\"developer\":5,\"project_adm\":5,\"project_dev\":5},\"access_lists\":{\"admin\":{\"id\":\"pl-a\",\"max_entries\":5,\"operation\":true},\"developer\":{\"id\":\"pl-d\",\"max_entries\":5,\"operation\":true},\"project_adm\":{\"id\":\"pl-pa\",\"max_entries\":5,\"operation\":false},\"project_dev\":{\"id\":\"pl-pd\",\"max_entries\":5,\"operation\":false}}}" }
  }
  variables {
    was = { project_access = false, ami = "ami-0123456789abcdef0" }
  }
  assert {
    condition     = module.ec2_was[0].access_sg_check == 10
    error_message = "접근자 SG 한도 계산: ${module.ec2_was[0].access_sg_check} / ALB ${module.ec2_was[0].alb_access_sg_check}"
  }
}

run "access_sg_project_true" {
  # EC2 용도마다 접근자 SG <접두어>-sg-<용도>acc-01 (SSH 포트). project_access = true → 목록 크기 합 20
  command = plan
  override_data {
    target = data.aws_ssm_parameter.network["routing"]
    values = { insecure_value = "{\"has_public\":false,\"has_tgw\":true,\"has_private_nat\":false,\"igw_id\":null,\"public_nat_ids\":{},\"private_nat_ids\":{},\"nat_public_ips\":[],\"tgw_id\":\"tgw-1\",\"corp_cidrs\":[\"10.0.0.0/8\"],\"peerings\":{},\"prefix_list_ids\":{\"access_ctl\":\"pl-1\",\"admin\":\"pl-a\",\"developer\":\"pl-d\",\"project_adm\":\"pl-pa\",\"project_dev\":\"pl-pd\"},\"prefix_list_max_entries\":{\"access_ctl\":5,\"admin\":5,\"developer\":5,\"project_adm\":5,\"project_dev\":5},\"access_lists\":{\"admin\":{\"id\":\"pl-a\",\"max_entries\":5,\"operation\":true},\"developer\":{\"id\":\"pl-d\",\"max_entries\":5,\"operation\":true},\"project_adm\":{\"id\":\"pl-pa\",\"max_entries\":5,\"operation\":false},\"project_dev\":{\"id\":\"pl-pd\",\"max_entries\":5,\"operation\":false}}}" }
  }
  variables {
    was = { project_access = true, ami = "ami-0123456789abcdef0", enable_alb = true }
  }
  assert {
    condition     = module.ec2_was[0].access_sg_check == 20 && module.ec2_was[0].alb_access_sg_check == 40 # ALB: 인증서 있음(02-shared) → 80, 443 두 포트 x 20
    error_message = "접근자 SG 한도 계산: ${module.ec2_was[0].access_sg_check} / ALB ${module.ec2_was[0].alb_access_sg_check}"
  }
}

run "eksadm_off_by_default" {
  command = plan
  assert {
    condition     = length(module.ec2_eksadm) == 0 && !contains(keys(local.purpose_sg_ids), "eksadm.app")
    error_message = "eksadm은 기본 꺼짐"
  }
}

run "eksadm_installs_tools" {
  command = plan
  variables {
    eksadm = {
      enabled          = true
      ami              = "ami-0123456789abcdef0"
      project_access   = true
      docker_data_root = "/data/docker"
      tools = {
        kubectl = { version = "1.33.4", sha256 = "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa" }
        docker  = { version = "29.1.2", sha256 = "bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb" }
        awscli  = { version = "2.31.5", sha256 = "cccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccc" }
      }
    }
  }
  override_data {
    target = data.aws_ssm_parameter.bootstrap_tools[0]
    values = { insecure_value = "{\"bucket\":\"hw-iac-dev-an2-s3-tools-01\",\"bucket_arn\":\"arn:aws:s3:::hw-iac-dev-an2-s3-tools-01\"}" }
  }
  override_data {
    target = module.ec2_eksadm[0].data.aws_ami.this
    values = { architecture = "x86_64" }
  }
  assert {
    condition     = keys(module.ec2_eksadm[0].tools.associations) == ["hw-iac-dev-an2-ssa-eksadmtools-01"] && module.ec2_eksadm[0].tools.document == "hw-iac-dev-an2-ssd-eksadmtools-01"
    error_message = "도구 설치: ${jsonencode(module.ec2_eksadm[0].tools)}"
  }
  assert {
    condition     = module.ec2_eksadm[0].tools.versions == { awscli = "2.31.5", docker = "29.1.2", kubectl = "1.33.4" } && module.ec2_eksadm[0].tools.arch == "linux-amd64"
    error_message = "도구: ${jsonencode(module.ec2_eksadm[0].tools)}"
  }
  assert {
    # 같은 단계 SG 이름표에 들어감 (04-eks가 contract로 받음)
    condition     = contains(keys(local.purpose_sg_ids), "eksadm.app") && output.eksadm != null
    error_message = "SG 이름표: ${jsonencode(keys(local.purpose_sg_ids))}"
  }
  assert {
    # ALB 없음, 서비스 SG 인바운드 기본 규칙 없음
    condition     = length([for k in keys(module.ec2_eksadm[0].sg_rules.ingress) : k if startswith(k, "base|")]) == 0
    error_message = "인바운드 기본 규칙: ${jsonencode(keys(module.ec2_eksadm[0].sg_rules.ingress))}"
  }
}

run "eksadm_without_tools" {
  # 도구 없이 접속 서버만 (문서·연결 없음)
  command = plan
  variables {
    eksadm = { enabled = true, ami = "ami-0123456789abcdef0", project_access = false }
  }
  override_data {
    target = data.aws_ssm_parameter.bootstrap_tools[0]
    values = { insecure_value = "{\"bucket\":\"hw-iac-dev-an2-s3-tools-01\"}" }
  }
  assert {
    condition     = module.ec2_eksadm[0].tools.document == null && length(module.ec2_eksadm[0].tools.associations) == 0
    error_message = "도구: ${jsonencode(module.ec2_eksadm[0].tools)}"
  }
}

run "reject_unknown_tool" {
  command = plan
  variables {
    eksadm = {
      enabled        = true
      ami            = "ami-0123456789abcdef0"
      project_access = false
      tools          = { eksctl = { version = "0.200.0", sha256 = "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa" } }
    }
  }
  expect_failures = [var.eksadm]
}

run "reject_eksadm_without_project_access" {
  command = plan
  variables {
    eksadm = { enabled = true, ami = "ami-0123456789abcdef0" }
  }
  override_data {
    target = data.aws_ssm_parameter.bootstrap_tools[0]
    values = { insecure_value = "{\"bucket\":\"hw-iac-dev-an2-s3-tools-01\"}" }
  }
  expect_failures = [output.project_access_check]
}

run "eksadm_packages_only" {
  # OS 패키지(git)만 넣어도 설치 문서·연결 생성
  command = plan
  variables {
    eksadm = { enabled = true, ami = "ami-0123456789abcdef0", project_access = false, packages = ["git"] }
  }
  override_data {
    target = data.aws_ssm_parameter.bootstrap_tools[0]
    values = { insecure_value = "{\"bucket\":\"hw-iac-dev-an2-s3-tools-01\"}" }
  }
  assert {
    condition     = module.ec2_eksadm[0].tools.document == "hw-iac-dev-an2-ssd-eksadmtools-01" && length(module.ec2_eksadm[0].tools.associations) == 1
    error_message = "도구: ${jsonencode(module.ec2_eksadm[0].tools)}"
  }
}
