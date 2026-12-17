# 04-eks (클러스터) 단계 루트 검사 (plan만, mock provider). terraform.tfvars 값을 사용합니다. 노드그룹·addon은 05-eks-node 테스트
# 앞 단계가 남긴 Parameter Store 값은 아래 override_data로 대신합니다.
mock_provider "aws" {
  mock_data "aws_ssm_parameter" {
    defaults = { insecure_value = "{\"backup_tag_keys\":{\"daily\":\"Backup-daily\",\"pitr\":\"Backup-pitr\"}}" }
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
  mock_data "aws_caller_identity" {
    defaults = { account_id = "111111111111", arn = "arn:aws:sts::111111111111:assumed-role/role-terraform-iac/i-0123" }
  }
  mock_data "aws_iam_session_context" {
    defaults = { issuer_arn = "arn:aws:iam::111111111111:role/role-terraform-iac" }
  }
  mock_data "aws_subnets" {
    defaults = { ids = [] }
  }
  # t3.large 기준: ENI 3 × ENI당 IP 12 = 노드당 36
  mock_data "aws_ec2_instance_type" {
    defaults = { maximum_network_interfaces = 3, maximum_ipv4_addresses_per_interface = 12 }
  }
  mock_data "aws_eks_addon_version" {
    defaults = { version = "v1.0.0-eksbuild.1" }
  }
  mock_data "aws_ami" {
    defaults = { root_device_name = "/dev/xvda", architecture = "x86_64" }
  }
  mock_resource "aws_eks_cluster" {
    defaults = {
      arn                   = "arn:aws:eks:ap-northeast-2:111111111111:cluster/mock"
      endpoint              = "https://MOCK.gr7.ap-northeast-2.eks.amazonaws.com"
      certificate_authority = [{ data = "Q0E=" }]
      identity              = [{ oidc = [{ issuer = "https://oidc.eks.ap-northeast-2.amazonaws.com/id/MOCK" }] }]
    }
  }
  mock_resource "aws_iam_role" {
    defaults = { arn = "arn:aws:iam::111111111111:role/mock" }
  }
  mock_resource "aws_iam_openid_connect_provider" {
    defaults = { arn = "arn:aws:iam::111111111111:oidc-provider/oidc.eks.ap-northeast-2.amazonaws.com/id/MOCK" }
  }
  mock_resource "aws_cloudwatch_log_group" {
    defaults = { arn = "arn:aws:logs:ap-northeast-2:111111111111:log-group:mock" }
  }
  mock_resource "aws_kms_key" {
    defaults = { arn = "arn:aws:kms:ap-northeast-2:111111111111:key/mock" }
  }
}

override_data {
  target = data.aws_ssm_parameter.network["base"]
  values = { insecure_value = "{\"contract_version\":1,\"site\":\"simple\",\"layout_version\":\"v1\",\"vpc_id\":\"vpc-1\",\"vpc_name\":\"hw-iac-dev-an2-vpc-simple-01\",\"name_prefix\":\"hw-iac-dev-an2\",\"azs\":[\"ap-northeast-2a\",\"ap-northeast-2b\"],\"az_short\":{\"ap-northeast-2a\":\"a\",\"ap-northeast-2b\":\"b\"},\"vpc_cidrs\":[\"10.227.0.0/23\",\"100.64.0.0/16\"],\"primary_cidr\":\"10.227.0.0/23\",\"extra_routable\":[],\"internal_cidr\":\"100.64.0.0/16\",\"enable_public\":false,\"resource_tags\":{\"VpcName\":\"simple-vpc\"}}" }
}
override_data {
  target = data.aws_ssm_parameter.network["subnets"]
  values = { insecure_value = "{\"ids\":{},\"cidrs\":{},\"manual\":{},\"internal_groups\":{\"eks\":{\"ap-northeast-2a\":\"100.64.0.0/21\",\"ap-northeast-2b\":\"100.64.8.0/21\"}},\"internal\":{}}" }
}
override_data {
  target = data.aws_ssm_parameter.network["routing"]
  values = { insecure_value = "{\"has_public\":false,\"has_tgw\":true,\"has_private_nat\":true,\"igw_id\":null,\"public_nat_ids\":{},\"private_nat_ids\":{\"ap-northeast-2a\":\"nat-pa\",\"ap-northeast-2b\":\"nat-pb\"},\"nat_public_ips\":[],\"tgw_id\":\"tgw-1\",\"corp_cidrs\":[\"10.0.0.0/8\"],\"peerings\":{},\"prefix_list_ids\":{},\"prefix_list_max_entries\":{},\"access_lists\":{}}" }
}
override_data {
  target = data.aws_ssm_parameter.network["endpoints"]
  values = { insecure_value = "{\"ids\":{},\"gateway\":{\"s3\":\"vpce-s3\"},\"interface\":[\"ssm\",\"ec2\",\"ecr.api\",\"ecr.dkr\",\"sts\",\"logs\",\"monitoring\",\"eks\",\"eks-auth\",\"elasticloadbalancing\"],\"vpce_sg_id\":\"sg-vpce\"}" }
}
override_data {
  target = data.aws_ssm_parameter.network["dns"]
  values = { insecure_value = "{\"zone_name\":\"simple.internal\",\"private_zone_id\":\"Z123\",\"public_zone_id\":null,\"parent_zone_id\":null}" }
}
override_data {
  target = data.aws_ssm_parameter.bootstrap_tools[0]
  values = { insecure_value = "{\"bucket\":\"hw-iac-dev-an2-s3-tools-01\",\"bucket_arn\":\"arn:aws:s3:::hw-iac-dev-an2-s3-tools-01\"}" }
}
# EKS 관리 서버 서브넷: 01-network가 태그 Use-eksadm을 붙인 routable 서브넷 (AZ마다 하나)
override_data {
  target = module.eksadm_common[0].module.subnet_eksadm.data.aws_subnets.use["ap-northeast-2a"]
  values = { ids = ["subnet-adm-a"] }
}
override_data {
  target = module.eksadm_common[0].module.subnet_eksadm.data.aws_subnets.use["ap-northeast-2b"]
  values = { ids = ["subnet-adm-b"] }
}
override_data {
  target = data.aws_ssm_parameter.bootstrap_kms[0]
  values = { insecure_value = "{\"key_arns\":{\"logs\":\"arn:aws:kms:ap-northeast-2:111111111111:key/logs\",\"ebs\":\"arn:aws:kms:ap-northeast-2:111111111111:key/ebs\"}}" }
}

# 배포 방식 (00-bootstrap deploy): 기본 standalone (DNS 전달 값 없음). DNS 전달 run은 값을 직접 넣음
override_data {
  target = data.aws_ssm_parameter.bootstrap_deploy[0]
  values = { insecure_value = "{\"mode\":\"standalone\",\"runner_account_id\":null}" }
}

variables {
  # 사이트 src/cluster*.csv를 읽지 않음 (CSV를 넣은 사이트에서도 결과가 같게). CSV 검사 run은 값을 직접 넣음
  cluster_csv = ""
  eks_cluster = {
    kubernetes_version = "1.37"
    service_ipv4_cidr  = "172.20.0.0/16"
    backup_plans       = ["daily"]
  }
}

run "no_eks_by_default" {
  command = plan
  variables {
    eks_cluster = null
  }
  assert {
    condition     = length(module.eks_common) == 0 && length(module.eks_cluster) == 0 && output.settings == null
    error_message = "eks_cluster = null이면 아무것도 만들지 않음"
  }
}

run "cluster_defaults" {
  # 내부 대역 EKS 4칸 서브넷 (mgmt [0] /24, svc1 [2-3] /23, svc2 [4-5], svc3 [6-7]), 컨트롤 플레인은 mgmt 칸
  # base addon 3개, vpc-cni 역할(cni), 관리자 = Terraform 실행 역할 + eksadm, 백업 태그, 컨트롤 플레인 로그만
  command = plan
  assert {
    condition = (
      output.settings.cluster_name == "hw-iac-dev-an2-eks-main-01" && output.settings.cp_tagged == false &&
      jsonencode(output.settings.slot_subnet_cidrs.mgmt) == jsonencode({ "ap-northeast-2a" = "100.64.0.0/24", "ap-northeast-2b" = "100.64.8.0/24" }) &&
      jsonencode(output.settings.slot_subnet_cidrs.svc1) == jsonencode({ "ap-northeast-2a" = "100.64.2.0/23", "ap-northeast-2b" = "100.64.10.0/23" }) &&
      jsonencode(output.settings.slot_subnet_cidrs.svc3) == jsonencode({ "ap-northeast-2a" = "100.64.6.0/23", "ap-northeast-2b" = "100.64.14.0/23" })
    )
    error_message = "서브넷: ${jsonencode(output.settings.slot_subnet_cidrs)}"
  }
  assert {
    condition = (
      jsonencode(output.settings.base_addons) == jsonencode(["eks-pod-identity-agent", "kube-proxy", "vpc-cni"]) &&
      jsonencode(output.settings.pod_roles) == jsonencode(["cni"]) &&
      output.settings.admins == 2 && jsonencode(output.settings.backup_tags) == jsonencode({ "Backup-daily" = "true" }) &&
      jsonencode(output.settings.log_groups) == jsonencode(["/aws/eks/hw-iac-dev-an2-eks-main-01/cluster"]) &&
      output.settings.from_csv == false
    )
    error_message = "설정: ${jsonencode(output.settings)}"
  }
}

run "cluster_from_csv" {
  # src/cluster.csv 한 줄 (tfvars eks_cluster = null). 여러 값은 ;, base addon 버전 지정
  command = plan
  variables {
    eks_cluster = null
    cluster_csv = "key,kubernetes_version,service_ipv4_cidr,admin_role_arns,backup_plans,vpc_cni_version,memo\nprod,1.37,172.21.0.0/16,arn:aws:iam::111111111111:role/A;arn:aws:iam::111111111111:role/B,daily,v1.20.0-eksbuild.1,메모\n"
  }
  assert {
    condition = (
      output.settings.from_csv == true && output.settings.cluster_name == "hw-iac-dev-an2-eks-prod-01" &&
      output.settings.admins == 4 && jsonencode(output.settings.backup_tags) == jsonencode({ "Backup-daily" = "true" }) &&
      module.eks_cluster[0].cluster.version == "1.37"
    )
    error_message = "CSV: ${jsonencode(output.settings)}"
  }
}

run "reject_csv_and_tfvars_both" {
  command = plan
  variables {
    cluster_csv = "key,kubernetes_version,service_ipv4_cidr\nprod,1.37,172.21.0.0/16\n"
  }
  expect_failures = [output.cluster_csv_check]
}

run "reject_bad_csv" {
  command = plan
  variables {
    eks_cluster = null
    cluster_csv = "key,kubernetes_version,service_ipv4_cidr,vpc_cni_version\nProd,137,not-a-cidr,latest\n"
  }
  expect_failures = [output.cluster_csv_check]
}

run "control_plane_in_tagged_subnet" {
  # 태그 Use-eks-mgmt 서브넷이 AZ마다 있으면 컨트롤 플레인은 그 서브넷 (routable). 내부 대역 4칸은 그대로 만듦
  command = plan
  override_data {
    target = module.eks_common[0].module.cp_subnet_use.data.aws_subnets.use["ap-northeast-2a"]
    values = { ids = ["subnet-mgmta"] }
  }
  override_data {
    target = module.eks_common[0].module.cp_subnet_use.data.aws_subnets.use["ap-northeast-2b"]
    values = { ids = ["subnet-mgmtb"] }
  }
  assert {
    condition     = output.settings.cp_tagged == true && toset(output.control_plane_check) == toset(["subnet-mgmta", "subnet-mgmtb"]) && length(output.settings.slot_subnet_cidrs.mgmt) == 2
    error_message = "컨트롤 플레인 서브넷: ${jsonencode(output.control_plane_check)}"
  }
}

run "control_plane_in_ekscp_subnet" {
  # 태그 Use-ekscp 서브넷(컨트롤 플레인 전용, VPC 밖에서 닿음)이 있으면 Use-eks-<노드그룹>보다 먼저 고름 (2026-12-15)
  command = plan
  override_data {
    target = module.eks_common[0].module.cp_ekscp_use.data.aws_subnets.use["ap-northeast-2a"]
    values = { ids = ["subnet-cpa"] }
  }
  override_data {
    target = module.eks_common[0].module.cp_ekscp_use.data.aws_subnets.use["ap-northeast-2b"]
    values = { ids = ["subnet-cpb"] }
  }
  override_data {
    target = module.eks_common[0].module.cp_subnet_use.data.aws_subnets.use["ap-northeast-2a"]
    values = { ids = ["subnet-mgmta"] }
  }
  override_data {
    target = module.eks_common[0].module.cp_subnet_use.data.aws_subnets.use["ap-northeast-2b"]
    values = { ids = ["subnet-mgmtb"] }
  }
  override_data {
    target = module.eks_common[0].data.aws_subnet.cp_ekscp["ap-northeast-2a"]
    values = { id = "subnet-cpa", available_ip_address_count = 11 }
  }
  override_data {
    target = module.eks_common[0].data.aws_subnet.cp_ekscp["ap-northeast-2b"]
    values = { id = "subnet-cpb", available_ip_address_count = 11 }
  }
  assert {
    condition     = output.settings.cp_source == "ekscp" && output.settings.cp_tagged == true && toset(output.control_plane_check) == toset(["subnet-cpa", "subnet-cpb"])
    error_message = "컨트롤 플레인 서브넷: ${output.settings.cp_source} ${jsonencode(output.control_plane_check)}"
  }
}

run "warn_ekscp_few_free_ips" {
  # Use-ekscp 서브넷의 빈 IP가 6개 미만이면 경고 (EKS 업그레이드 실패 가능)
  command = plan
  override_data {
    target = module.eks_common[0].module.cp_ekscp_use.data.aws_subnets.use["ap-northeast-2a"]
    values = { ids = ["subnet-cpa"] }
  }
  override_data {
    target = module.eks_common[0].module.cp_ekscp_use.data.aws_subnets.use["ap-northeast-2b"]
    values = { ids = ["subnet-cpb"] }
  }
  override_data {
    target = module.eks_common[0].data.aws_subnet.cp_ekscp["ap-northeast-2a"]
    values = { id = "subnet-cpa", available_ip_address_count = 3 }
  }
  override_data {
    target = module.eks_common[0].data.aws_subnet.cp_ekscp["ap-northeast-2b"]
    values = { id = "subnet-cpb", available_ip_address_count = 11 }
  }
  expect_failures = [check.cp_free_ips]
}

run "reject_no_internal_and_no_tagged" {
  # 내부 대역도 태그 서브넷도 없으면 컨트롤 플레인 서브넷이 없어 plan에서 막음
  command = plan
  override_data {
    target = data.aws_ssm_parameter.network["subnets"]
    values = { insecure_value = "{\"ids\":{},\"cidrs\":{},\"manual\":{},\"internal_groups\":{},\"internal\":{}}" }
  }
  expect_failures = [output.control_plane_check]
}

run "reject_missing_endpoints" {
  command = plan
  variables {
    eksadm = { enabled = false } # EKS endpoint 검사만 (eksadm도 logs·monitoring endpoint를 따로 검사)
  }
  override_data {
    target = data.aws_ssm_parameter.network["endpoints"]
    values = { insecure_value = "{\"ids\":{},\"gateway\":{\"s3\":\"vpce-s3\"},\"interface\":[\"ssm\",\"logs\"],\"vpce_sg_id\":\"sg-vpce\"}" }
  }
  expect_failures = [output.endpoint_check, check.eksadm]
}

############################################################
# EKS 관리 서버 (eksadm): 클러스터와 함께 생성 (03-compute 없이)
############################################################
run "eksadm_with_cluster" {
  # 태그 Use-eksadm 서브넷에 서버, 도구 설치, 클러스터 SG에 eksadm SG → 443, 관리자 키 eksadm
  command = plan
  assert {
    condition = (
      length(module.ec2_eksadm) == 1 && module.eksadm_common[0].contract.subnet_use == "eksadm" &&
      module.eksadm_common[0].contract.subnet_ids["ap-northeast-2a"] == "subnet-adm-a" && module.eksadm_common[0].contract.subnet_ids["ap-northeast-2b"] == "subnet-adm-b"
    )
    error_message = "eksadm 서브넷: ${jsonencode(module.eksadm_common[0].contract.subnet_ids)}"
  }
  assert {
    condition     = keys(module.ec2_eksadm[0].tools.associations) == ["hw-iac-dev-an2-ssa-eksadmtools-01"] && module.ec2_eksadm[0].tools.versions.kubectl == "1.37.3"
    error_message = "도구: ${jsonencode(module.ec2_eksadm[0].tools)}"
  }
  assert {
    # 데이터 디스크 /data (terraform.tfvars): 볼륨 + SSM 마운트, docker 데이터는 /data/docker
    condition     = keys(module.ec2_eksadm[0].data_volumes) == ["/dev/sdf"] && module.ec2_eksadm[0].data_volumes["/dev/sdf"].mount_point == "/data" && length(module.ec2_eksadm[0].volume_mount) == 1
    error_message = "데이터 디스크: ${jsonencode(module.ec2_eksadm[0].data_volumes)} / 마운트 ${jsonencode(module.ec2_eksadm[0].volume_mount)}"
  }
  assert {
    condition     = contains(keys(local.cluster_admins), "eksadm") && length(local.cluster_admins) == 2
    error_message = "관리자: ${jsonencode(keys(local.cluster_admins))}"
  }
  assert {
    condition     = contains(module.eks_common[0].sg_base_rules, "cluster|ingress|tcp|443|443|sg:eksadm")
    error_message = "클러스터 SG 기본 규칙: ${jsonencode(module.eks_common[0].sg_base_rules)}"
  }
}

run "eksadm_falls_back_to_ec2_subnet" {
  # Use-eksadm 서브넷이 없으면 Use-ec2 서브넷 (routable EC2 서브넷)
  command = plan
  override_data {
    target = module.eksadm_common[0].module.subnet_eksadm.data.aws_subnets.use["ap-northeast-2a"]
    values = { ids = [] }
  }
  override_data {
    target = module.eksadm_common[0].module.subnet_eksadm.data.aws_subnets.use["ap-northeast-2b"]
    values = { ids = [] }
  }
  override_data {
    target = module.eksadm_common[0].module.subnet_ec2.data.aws_subnets.use["ap-northeast-2a"]
    values = { ids = ["subnet-ec2-a"] }
  }
  override_data {
    target = module.eksadm_common[0].module.subnet_ec2.data.aws_subnets.use["ap-northeast-2b"]
    values = { ids = ["subnet-ec2-b"] }
  }
  assert {
    condition     = module.eksadm_common[0].contract.subnet_use == "ec2" && module.eksadm_common[0].contract.subnet_ids["ap-northeast-2a"] == "subnet-ec2-a"
    error_message = "eksadm 서브넷: ${jsonencode(module.eksadm_common[0].contract)}"
  }
}

run "reject_eksadm_without_subnet" {
  # routable 태그 서브넷(Use-eksadm, Use-ec2)이 없으면 서버를 만들지 않고 plan에서 막음
  command = plan
  override_data {
    target = module.eksadm_common[0].module.subnet_eksadm.data.aws_subnets.use["ap-northeast-2a"]
    values = { ids = [] }
  }
  override_data {
    target = module.eksadm_common[0].module.subnet_eksadm.data.aws_subnets.use["ap-northeast-2b"]
    values = { ids = [] }
  }
  expect_failures = [output.eksadm]
}

run "eksadm_disabled" {
  # 끄면 서버·도구 버킷 조회·443 허용·관리자 등록 모두 없음 (경고만)
  command = plan
  variables {
    eksadm = { enabled = false }
  }
  assert {
    condition = (
      length(module.eksadm_common) == 0 && length(module.ec2_eksadm) == 0 && length(data.aws_ssm_parameter.bootstrap_tools) == 0 &&
      !contains(keys(local.cluster_admins), "eksadm") && !contains(module.eks_common[0].sg_base_rules, "cluster|ingress|tcp|443|443|sg:eksadm")
    )
    error_message = "eksadm 꺼짐: 관리자 ${jsonencode(keys(local.cluster_admins))}"
  }
  expect_failures = [check.eksadm] # 경고 (접속 경로를 사이트가 따로 마련)
}

run "eksadm_role_registered_once" {
  # eksadm에서 04-eks를 돌리면 실행 역할 = eksadm 역할 → 관리자 등록은 키 eksadm 하나만
  command = plan
  override_data {
    target = data.aws_iam_session_context.current
    values = { issuer_arn = "arn:aws:iam::111111111111:role/hw-iac-dev-an2-role-eksadm-01" }
  }
  assert {
    condition     = length(local.cluster_admins) == 1 && contains(keys(local.cluster_admins), "eksadm")
    error_message = "관리자: ${jsonencode(local.cluster_admins)}"
  }
}

run "reject_eksadm_without_project_access" {
  command = plan
  variables {
    eksadm = { ami = "ami-0123456789abcdef0" }
  }
  expect_failures = [output.eksadm]
}

run "reject_unknown_tool" {
  command = plan
  variables {
    eksadm = {
      ami            = "ami-0123456789abcdef0"
      project_access = false
      tools          = { eksctl = { version = "0.200.0", sha256 = "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa" } }
    }
  }
  expect_failures = [var.eksadm]
}

run "eksadm_auto_grow_and_weekend_stop" {
  # 02-shared EC2 운영 Lambda(자동 증설·주말 중지)를 eksadm도 씀: 데이터 디스크 알람 → 02-shared 증설 Lambda
  command = plan
  variables {
    eksadm = {
      ami                 = "ami-0123456789abcdef0"
      project_access      = false
      weekend_stop_enable = true
      ebs_volumes         = [{ device_name = "/dev/sdf", volume_size = 100, mount_point = "/data", auto_grow = { max_size = 300 } }]
    }
  }
  override_data {
    target = data.aws_ssm_parameter.shared[0]
    values = { insecure_value = "{\"backup_tag_keys\":{\"daily\":\"Backup-daily\"},\"ebs_grow\":{\"enabled\":true,\"lambda_arn\":\"arn:aws:lambda:ap-northeast-2:111111111111:function:hw-iac-dev-an2-lbd-ebsgrow-01\",\"tag_key\":\"EBS_AUTO_GROW\",\"alarm_mark\":\"-ebsgrow-\"},\"weekend_stop\":{\"enabled\":true,\"tag_key\":\"WEEKEND_STOP_ENABLE\"}}" }
  }
  override_data {
    target = module.ec2_eksadm[0].data.aws_ebs_volumes.grow[0]
    values = { ids = [] }
  }
  assert {
    condition     = module.ec2_eksadm[0].auto_grow.alarms == ["hw-iac-dev-an2-alm-eksadm-ebsgrow-sdf-01"] && module.ec2_eksadm[0].auto_grow.tag_enabled
    error_message = "자동 증설: ${jsonencode(module.ec2_eksadm[0].auto_grow)}"
  }
}

run "reject_eksadm_auto_grow_without_shared_lambda" {
  command = plan
  variables {
    eksadm = { ami = "ami-0123456789abcdef0", project_access = false, root_auto_grow = { max_size = 100 } }
  }
  expect_failures = [output.eksadm]
}

# ── DNS 전달 값 (cicd 01-network가 읽음, 2026-12-17) ──
run "dns_forward_off_in_standalone" {
  command = plan
  override_data {
    target = data.aws_ssm_parameter.network["dns"]
    values = { insecure_value = "{\"zone_name\":\"simple.internal\",\"private_zone_id\":\"Z123\",\"resolver_inbound_ips\":[\"10.227.0.10\",\"10.227.0.20\"]}" }
  }
  assert {
    condition     = length(module.dns_forward) == 0 && length(module.dns_forward_share) == 0 && strcontains(output.dns_forward.reason, "standalone")
    error_message = "standalone이면 만들지 않음: ${jsonencode(output.dns_forward)}"
  }
}

run "dns_forward_shared_to_devops_in_service" {
  # 계정 분리: advanced 파라미터 + RAM 공유 (대상 = 00-bootstrap runner_account_id)
  command = plan
  override_data {
    target = data.aws_ssm_parameter.bootstrap_deploy[0]
    values = { insecure_value = "{\"mode\":\"service\",\"runner_account_id\":\"222222222222\"}" }
  }
  override_data {
    target = data.aws_ssm_parameter.network["dns"]
    values = { insecure_value = "{\"zone_name\":\"simple.internal\",\"private_zone_id\":\"Z123\",\"resolver_inbound_ips\":[\"10.227.0.10\",\"10.227.0.20\"]}" }
  }
  assert {
    condition     = length(module.dns_forward) == 1 && module.dns_forward[0].names == { "dns-forward" = "/iac/simple/04-eks/dns-forward" } && module.dns_forward[0].tiers == { "dns-forward" = "Advanced" }
    error_message = "파라미터: ${jsonencode(module.dns_forward[0].names)}"
  }
  assert {
    condition     = local.dns_fwd_value.target_ips == ["10.227.0.10", "10.227.0.20"] && output.dns_forward.shared_to == "222222222222"
    error_message = "값·공유: ${jsonencode(output.dns_forward)}"
  }
  assert {
    condition     = length(module.dns_forward_share) == 1 && length(module.dns_forward_share_principal) == 1 && length(module.dns_forward_share_resource) == 1
    error_message = "RAM 공유가 있어야 함"
  }
}

run "dns_forward_not_shared_with_cicd_same_account" {
  # 한 계정 (with_cicd): 파라미터만, 공유 없음 (cicd 01-network가 경로로 읽음)
  command = plan
  override_data {
    target = data.aws_ssm_parameter.bootstrap_deploy[0]
    values = { insecure_value = "{\"mode\":\"with_cicd\",\"runner_account_id\":\"111111111111\"}" }
  }
  override_data {
    target = data.aws_ssm_parameter.network["dns"]
    values = { insecure_value = "{\"zone_name\":\"simple.internal\",\"private_zone_id\":\"Z123\",\"resolver_inbound_ips\":[\"10.227.0.10\",\"10.227.0.20\"]}" }
  }
  assert {
    condition     = length(module.dns_forward) == 1 && length(module.dns_forward_share) == 0 && output.dns_forward.shared_to == null
    error_message = "with_cicd: ${jsonencode(output.dns_forward)}"
  }
}

run "dns_forward_off_without_resolver_inbound" {
  command = plan
  override_data {
    target = data.aws_ssm_parameter.bootstrap_deploy[0]
    values = { insecure_value = "{\"mode\":\"service\",\"runner_account_id\":\"222222222222\"}" }
  }
  assert {
    condition     = length(module.dns_forward) == 0 && strcontains(output.dns_forward.reason, "resolver_inbound")
    error_message = "inbound 없으면 만들지 않음: ${jsonencode(output.dns_forward)}"
  }
}
