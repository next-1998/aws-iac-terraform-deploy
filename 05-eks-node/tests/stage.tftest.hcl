# 05-eks-node 단계 루트 검사 (plan만, mock provider). terraform.tfvars 값을 사용합니다.
# 앞 단계가 남긴 Parameter Store 값(04-eks 클러스터 계약 포함)은 아래 override_data로 대신합니다.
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
  target = data.aws_ssm_parameter.bootstrap_kms[0]
  values = { insecure_value = "{\"key_arns\":{\"logs\":\"arn:aws:kms:ap-northeast-2:111111111111:key/logs\",\"ebs\":\"arn:aws:kms:ap-northeast-2:111111111111:key/ebs\"}}" }
}

# 04-eks 클러스터 계약 (/iac/<site>/04-eks/cluster): 내부 대역 EKS 4칸 서브넷, base addon, cni 역할
override_data {
  target = data.aws_ssm_parameter.cluster[0]
  values = { insecure_value = "{\"key\":\"main\",\"eksadm\":{\"instance_id\":\"i-eksadm\",\"role_arn\":\"arn:aws:iam::111111111111:role/hw-iac-dev-an2-role-eksadm-01\",\"sg_id\":\"sg-eksadm\"},\"cluster_key\":\"main\",\"name\":\"hw-iac-dev-an2-eks-main-01\",\"cluster_name\":\"hw-iac-dev-an2-eks-main-01\",\"ready_name\":\"hw-iac-dev-an2-eks-main-01\",\"arn\":\"arn:aws:eks:ap-northeast-2:111111111111:cluster/hw-iac-dev-an2-eks-main-01\",\"version\":\"1.37\",\"endpoint\":\"https://MOCK.gr7.ap-northeast-2.eks.amazonaws.com\",\"certificate_authority\":\"Q0E=\",\"service_ipv4_cidr\":\"172.20.0.0/16\",\"cluster_security_group_id\":\"sg-cluster\",\"slot_subnet_ids\":{\"mgmt\":{\"ap-northeast-2a\":\"subnet-ma\",\"ap-northeast-2b\":\"subnet-mb\"},\"svc1\":{\"ap-northeast-2a\":\"subnet-1a\",\"ap-northeast-2b\":\"subnet-1b\"},\"svc2\":{\"ap-northeast-2a\":\"subnet-2a\",\"ap-northeast-2b\":\"subnet-2b\"},\"svc3\":{\"ap-northeast-2a\":\"subnet-3a\",\"ap-northeast-2b\":\"subnet-3b\"}},\"slot_subnet_cidrs\":{\"mgmt\":{\"ap-northeast-2a\":\"100.64.0.0/24\",\"ap-northeast-2b\":\"100.64.8.0/24\"},\"svc1\":{\"ap-northeast-2a\":\"100.64.2.0/23\",\"ap-northeast-2b\":\"100.64.10.0/23\"},\"svc2\":{\"ap-northeast-2a\":\"100.64.4.0/23\",\"ap-northeast-2b\":\"100.64.12.0/23\"},\"svc3\":{\"ap-northeast-2a\":\"100.64.6.0/23\",\"ap-northeast-2b\":\"100.64.14.0/23\"}},\"base_addons\":{\"vpc-cni\":\"v1.0.0-eksbuild.1\",\"kube-proxy\":\"v1.0.0-eksbuild.1\",\"eks-pod-identity-agent\":\"v1.0.0-eksbuild.1\"},\"pod_roles\":{\"cni\":\"arn:aws:iam::111111111111:role/cni\"}}" }
}

variables {
  # 사이트 src/node_groups*.csv를 읽지 않음 (CSV를 넣은 사이트에서도 결과가 같게). CSV 검사 run은 값을 직접 넣음
  node_groups_csv = ""
  eks_node_groups = {
    mgmt = { slot = "mgmt", instance_types = ["t3.large"] }
    app  = { slot = "svc1", instance_types = ["t3.large"], max_size = 6, taints = [{ key = "role", value = "app", effect = "NO_SCHEDULE" }] }
  }
  eks_log_namespaces = ["app", "batch"]
}

run "no_nodes_by_default" {
  command = plan
  variables {
    eks_node_groups = {}
  }
  assert {
    condition     = length(module.eks_node_common) == 0 && length(module.eks_nodegroup) == 0 && length(data.aws_ssm_parameter.cluster) == 0 && output.settings == null
    error_message = "노드그룹이 없으면 아무것도 만들지 않고 04-eks 값도 읽지 않음"
  }
}

run "internal_auto_subnets_and_defaults" {
  # 태그 Use-eks-* 서브넷이 없으면 내부 대역 EKS 칸 고정 자리. mgmt = [0] /24, svc1 = [2-3] /23
  command = plan
  assert {
    condition = (
      output.settings.cluster_name == "hw-iac-dev-an2-eks-main-01" &&
      jsonencode(output.settings.ng_subnet_cidrs.mgmt) == jsonencode({ "ap-northeast-2a" = "100.64.0.0/24", "ap-northeast-2b" = "100.64.8.0/24" }) &&
      jsonencode(output.settings.ng_subnet_cidrs.app) == jsonencode({ "ap-northeast-2a" = "100.64.2.0/23", "ap-northeast-2b" = "100.64.10.0/23" }) &&
      output.settings.mgmt_node_group == "mgmt" && output.settings.ng_tagged.app == false
    )
    error_message = "서브넷: ${jsonencode(output.settings.ng_subnet_cidrs)}"
  }
  assert {
    # node addon 10개 (adot는 ECR Public 이미지라 기본 꺼짐), 이 단계 Pod Identity 역할 (cni는 04-eks)
    condition = (
      length(output.settings.addons_node) == 10 && !contains(output.settings.addons_node, "external-dns") && !contains(output.settings.addons_node, "adot") &&
      jsonencode(output.settings.pod_roles) == jsonencode(["cwagent", "ebscsi", "efscsi", "efsnode", "fluentbit", "nfm"])
    )
    error_message = "addon·역할: ${jsonencode(output.settings)}"
  }
  assert {
    # 계약: base addon·cni 역할(04-eks)과 합쳐서 06-eks-pod에 넘김
    condition = (
      contains(keys(output.nodes.addons), "vpc-cni") && contains(keys(output.nodes.addons), "coredns") &&
      contains(keys(output.nodes.pod_roles), "cni") && contains(keys(output.nodes.pod_roles), "fluentbit")
    )
    error_message = "계약: ${jsonencode(keys(output.nodes.addons))} ${jsonencode(keys(output.nodes.pod_roles))}"
  }
  assert {
    condition = jsonencode(output.settings.log_groups) == jsonencode([
      "/aws/containerinsights/hw-iac-dev-an2-eks-main-01/performance",
      "/hw-iac-dev-an2-vpc-simple-01/eks/hw-iac-dev-an2-eks-main-01/node",
      "/hw-iac-dev-an2-vpc-simple-01/eks/hw-iac-dev-an2-eks-main-01/pod/_others",
      "/hw-iac-dev-an2-vpc-simple-01/eks/hw-iac-dev-an2-eks-main-01/pod/app",
      "/hw-iac-dev-an2-vpc-simple-01/eks/hw-iac-dev-an2-eks-main-01/pod/batch",
    ])
    error_message = "로그 그룹: ${jsonencode(output.settings.log_groups)}"
  }
  assert {
    # fluent-bit: namespace마다 출력 + _others는 목록 제외 정규식, cloudwatch-observability는 지표만
    condition = (
      strcontains(output.settings.configs["fluent-bit"], "pod/app") &&
      strcontains(output.settings.configs["fluent-bit"], "(?!(app|batch)_)") &&
      strcontains(output.settings.configs["fluent-bit"], "auto_create_group   Off") &&
      jsondecode(output.settings.configs["amazon-cloudwatch-observability"]).containerLogs.enabled == false &&
      jsondecode(output.settings.configs["amazon-cloudwatch-observability"]).applicationSignals.enabled == false
    )
    error_message = "addon 설정: ${jsonencode(output.settings.configs)}"
  }
  assert {
    condition     = module.eks_nodegroup["app"].capacity.ok && module.eks_nodegroup["app"].capacity.max_nodes == 28
    error_message = "노드 수 검사 (svc1 /23 × 2 = 1014 IP / 노드당 36 = 28대): ${jsonencode(module.eks_nodegroup["app"].capacity)}"
  }
}

run "tagged_subnet_for_node_group" {
  # 태그 Use-eks-app 서브넷이 AZ마다 있으면 그 서브넷 (routable 배치)
  command = plan
  override_data {
    target = module.eks_node_common[0].module.subnet_use["app"].data.aws_subnets.use["ap-northeast-2a"]
    values = { ids = ["subnet-appa"] }
  }
  override_data {
    target = module.eks_node_common[0].module.subnet_use["app"].data.aws_subnets.use["ap-northeast-2b"]
    values = { ids = ["subnet-appb"] }
  }
  override_data {
    target = module.eks_node_common[0].module.subnet_use["app"].data.aws_subnet.use["ap-northeast-2a"]
    values = { cidr_block = "10.227.4.0/24", tags = { Name = "cust-app-a" } }
  }
  override_data {
    target = module.eks_node_common[0].module.subnet_use["app"].data.aws_subnet.use["ap-northeast-2b"]
    values = { cidr_block = "10.227.5.0/24", tags = { Name = "cust-app-b" } }
  }
  assert {
    condition     = output.settings.ng_tagged.app && jsonencode(output.settings.ng_subnet_cidrs.app) == jsonencode({ "ap-northeast-2a" = "10.227.4.0/24", "ap-northeast-2b" = "10.227.5.0/24" })
    error_message = "태그 서브넷: ${jsonencode(output.settings.ng_subnet_cidrs)}"
  }
}

run "custom_ami_node_group" {
  command = plan
  variables {
    eks_node_groups = {
      mgmt = { slot = "mgmt", instance_types = ["t3.large"], ami_id = "ami-0123456789abcdef0" }
    }
  }
  assert {
    condition     = module.eks_nodegroup["mgmt"].node_group.ami == "ami-0123456789abcdef0"
    error_message = "custom AMI가 최우선"
  }
}

run "reject_too_many_nodes" {
  command = plan
  variables {
    eks_node_groups = {
      mgmt = { slot = "mgmt", instance_types = ["t3.large"], max_size = 20 } # /24 × 2 = 502 IP / 36 = 13대
    }
  }
  expect_failures = [output.node_group_check]
}

run "reject_without_mgmt_node_group" {
  command = plan
  variables {
    eks_node_groups = {
      app = { slot = "svc1", instance_types = ["t3.large"] }
    }
  }
  expect_failures = [output.node_group_check]
}

run "node_groups_from_csv" {
  # src/node_groups.csv: 여러 값은 ;, labels k=v, taints key=value:NoSchedule. tfvars 노드그룹과 합침
  command = plan
  variables {
    eks_node_groups = {
      mgmt = { slot = "mgmt", instance_types = ["t3.large"] }
    }
    node_groups_csv = "no,name,slot,instance_types,min_size,desired_size,max_size,disk_size,capacity_type,architecture,ami_id,labels,taints,metadata_hop_limit,max_unavailable,memo\n1,batch,svc2,t3.large;t3a.large,0,0,4,,SPOT,,,workload=batch,dedicated=batch:NoSchedule,1,,배치\n"
  }
  assert {
    condition = (
      jsonencode(output.settings.from_csv) == jsonencode(["batch"]) &&
      output.settings.node_roles.batch == "svc" &&
      jsonencode(output.settings.ng_subnet_cidrs.batch) == jsonencode({ "ap-northeast-2a" = "100.64.4.0/23", "ap-northeast-2b" = "100.64.12.0/23" }) &&
      output.settings.node_labels.batch.workload == "batch" &&
      length([for t in output.settings.node_taints.batch : t if t.key == "dedicated" && t.value == "batch" && t.effect == "NO_SCHEDULE"]) == 1
    )
    error_message = "CSV 노드그룹: ${jsonencode(output.settings)}"
  }
}

run "reject_bad_node_groups_csv" {
  # 같은 no, 잘못된 slot, 숫자 아님, 잘못된 taint, tfvars와 같은 이름
  command = plan
  variables {
    node_groups_csv = "no,name,slot,instance_types,min_size,desired_size,max_size,disk_size,capacity_type,architecture,ami_id,labels,taints,metadata_hop_limit,max_unavailable,memo\n1,mgmt,mgmt,t3.large,,,,,,,,,,,,\n1,web,svc9,t3.large,x,,,,,,,,a=b:Bad,,,\n"
  }
  expect_failures = [output.node_groups_csv_check]
}

run "addons_csv_select" {
  # CSV로 고르기: external-dns 켜면 extdns 역할, fluent-bit 끄면 Pod·노드 로그 그룹 없음
  command = plan
  variables {
    addons_csv = "no,name,enabled,version,memo\n1,coredns,true,v1.11.4-eksbuild.2,\n2,external-dns,true,,\n"
  }
  assert {
    condition = (
      jsonencode(output.settings.pod_roles) == jsonencode(["extdns"]) &&
      output.addons_enabled["coredns"] == "v1.11.4-eksbuild.2" &&
      length(output.settings.log_groups) == 0
    )
    error_message = "CSV 선택: ${jsonencode(output.settings)} ${jsonencode(output.addons_enabled)}"
  }
}

run "reject_base_addon_in_csv" {
  # vpc-cni·kube-proxy·eks-pod-identity-agent는 04-eks가 관리 → 이 CSV에 넣으면 막힘
  command = plan
  variables {
    addons_csv = "no,name,enabled,version,memo\n1,vpc-cni,true,,\n2,coredns,true,,\n"
  }
  expect_failures = [output.addons_enabled]
}

run "reject_required_addon_off" {
  command = plan
  variables {
    addons_csv = "no,name,enabled,version,memo\n1,coredns,false,,\n"
  }
  expect_failures = [output.addons_enabled]
}

run "reject_adot_without_cert_manager" {
  command = plan
  variables {
    addons_csv = "no,name,enabled,version,memo\n1,coredns,true,,\n2,adot,true,,\n"
  }
  expect_failures = [output.addons_enabled]
}

run "reject_bad_csv" {
  command = plan
  variables {
    addons_csv = "no,name,enabled,version,memo\n1,coredns,true,,\n1,metrics-server,yes,1.0,\n3,not-an-addon,true,,\n"
  }
  expect_failures = [output.addons_enabled]
}

run "reject_public_image_addon_on_closed_network" {
  # adot는 이미지를 ECR Public에서 받음 → 인터넷 없는 VPC에서 켜면 plan에서 막힘 (cert-manager는 켬)
  command = plan
  variables {
    addons_csv = "no,name,enabled,version,memo\n1,coredns,true,,\n2,cert-manager,true,,\n3,adot,true,,\n"
  }
  expect_failures = [output.addons_enabled]
}

run "application_signals_can_be_enabled_by_site" {
  # Application Signals는 코드 기본값이라 사이트가 켤 수 있음. containerLogs는 코드가 강제 (끔)
  command = plan
  variables {
    eks_addon_configs = { "amazon-cloudwatch-observability" = "{\"applicationSignals\":{\"enabled\":true},\"containerLogs\":{\"enabled\":true}}" }
  }
  assert {
    condition = (
      jsondecode(output.settings.configs["amazon-cloudwatch-observability"]).applicationSignals.enabled == true &&
      jsondecode(output.settings.configs["amazon-cloudwatch-observability"]).containerLogs.enabled == false
    )
    error_message = "설정 합치기: ${output.settings.configs["amazon-cloudwatch-observability"]}"
  }
}

run "no_opensearch_by_default" {
  # 기본(eks_logs_to_opensearch = false): OpenSearch 출력·권한 정책 없음, 03-opensearch 값을 읽지 않음
  command = plan
  assert {
    condition     = length(data.aws_ssm_parameter.opensearch) == 0 && length(module.opensearch_access) == 0 && output.opensearch_check == null && !strcontains(output.settings.configs["fluent-bit"], "opensearch")
    error_message = "기본은 OpenSearch 전송 없음"
  }
}

run "opensearch_output" {
  # 켜면: fluent-bit에 opensearch 출력(aoss SigV4, 날짜별 인덱스 <클러스터>-*, 지정 namespace만) + 이 단계의 data access 정책
  command = plan
  variables {
    eks_logs_to_opensearch    = true
    eks_opensearch_namespaces = ["app"]
  }
  override_data {
    target = data.aws_ssm_parameter.opensearch[0]
    values = { insecure_value = "{\"key\":\"log\",\"name\":\"hw-iac-dev-an2-os-log-01\",\"arn\":\"arn:aws:aoss:ap-northeast-2:111111111111:collection/abc123\",\"endpoint\":\"https://abc123.ap-northeast-2.aoss.amazonaws.com\",\"host\":\"abc123.ap-northeast-2.aoss.amazonaws.com\"}" }
  }
  assert {
    condition = (
      strcontains(output.settings.configs["fluent-bit"], "Name                     opensearch") &&
      strcontains(output.settings.configs["fluent-bit"], "Host                     abc123.ap-northeast-2.aoss.amazonaws.com") &&
      strcontains(output.settings.configs["fluent-bit"], "AWS_Service_Name         aoss") &&
      strcontains(output.settings.configs["fluent-bit"], "Logstash_Prefix          hw-iac-dev-an2-eks-main-01-app") &&
      strcontains(output.settings.configs["fluent-bit"], "Merge_Log_Key       log_processed") &&
      strcontains(output.settings.configs["fluent-bit"], "pod/app")
    )
    error_message = "fluent-bit 설정: ${output.settings.configs["fluent-bit"]}"
  }
  assert {
    # app은 eks_log_namespaces에 있어 자기 인덱스만, 나머지(_others)로 갈 namespace는 없음
    condition     = jsonencode(output.opensearch_check.indexes) == jsonencode(["hw-iac-dev-an2-eks-main-01-app-YYYY-MM-DD"])
    error_message = "인덱스: ${jsonencode(output.opensearch_check)}"
  }
  assert {
    condition     = length(module.opensearch_access) == 1 && output.opensearch_check.policy == "hw-iac-dev-an2-os-eksmain" && output.opensearch_check.collection == "hw-iac-dev-an2-os-log-01"
    error_message = "data access 정책: ${jsonencode(output.opensearch_check)}"
  }
}

run "opensearch_index_per_namespace" {
  # namespace별 인덱스: eks_log_namespaces(app, batch)는 자기 인덱스, 나머지는 _others 인덱스
  command = plan
  variables {
    eks_logs_to_opensearch = true
  }
  override_data {
    target = data.aws_ssm_parameter.opensearch[0]
    values = { insecure_value = "{\"key\":\"log\",\"name\":\"hw-iac-dev-an2-os-log-01\",\"arn\":\"arn:aws:aoss:ap-northeast-2:111111111111:collection/abc123\",\"endpoint\":\"https://abc123.ap-northeast-2.aoss.amazonaws.com\",\"host\":\"abc123.ap-northeast-2.aoss.amazonaws.com\"}" }
  }
  assert {
    condition = jsonencode(output.opensearch_check.indexes) == jsonencode([
      "hw-iac-dev-an2-eks-main-01-app-YYYY-MM-DD", "hw-iac-dev-an2-eks-main-01-batch-YYYY-MM-DD", "hw-iac-dev-an2-eks-main-01-_others-YYYY-MM-DD",
    ])
    error_message = "인덱스: ${jsonencode(output.opensearch_check)}"
  }
  assert {
    # _others 출력은 목록 밖 namespace만 (CloudWatch _others와 같은 Match)
    condition     = strcontains(output.settings.configs["fluent-bit"], "Logstash_Prefix          hw-iac-dev-an2-eks-main-01-_others") && strcontains(output.settings.configs["fluent-bit"], "_(?!(app|batch)_)")
    error_message = "fluent-bit 설정: ${output.settings.configs["fluent-bit"]}"
  }
}

run "opensearch_listed_namespace_outside_log_groups" {
  # OpenSearch로 보낼 namespace 중 eks_log_namespaces에 없는 것(web)은 _others 인덱스로
  command = plan
  variables {
    eks_logs_to_opensearch    = true
    eks_opensearch_namespaces = ["app", "web"]
  }
  override_data {
    target = data.aws_ssm_parameter.opensearch[0]
    values = { insecure_value = "{\"key\":\"log\",\"name\":\"hw-iac-dev-an2-os-log-01\",\"arn\":\"arn:aws:aoss:ap-northeast-2:111111111111:collection/abc123\",\"endpoint\":\"https://abc123.ap-northeast-2.aoss.amazonaws.com\",\"host\":\"abc123.ap-northeast-2.aoss.amazonaws.com\"}" }
  }
  assert {
    condition = (
      jsonencode(output.opensearch_check.indexes) == jsonencode(["hw-iac-dev-an2-eks-main-01-app-YYYY-MM-DD", "hw-iac-dev-an2-eks-main-01-_others-YYYY-MM-DD"]) &&
      strcontains(output.settings.configs["fluent-bit"], "_(web)_.+")
    )
    error_message = "인덱스: ${jsonencode(output.opensearch_check)}"
  }
}

run "placement_separated_with_mgmt_and_svc" {
  # mgmt 칸 + svc 칸 노드그룹이 함께 있으면 관리·서비스 Pod 강제 분리 (06-eks-pod·07-eks-app이 selector를 씀)
  command = plan
  assert {
    condition = (
      output.settings.placement.separated == true &&
      output.settings.node_roles.mgmt == "mgmt" && output.settings.node_roles.app == "svc" &&
      output.settings.node_labels.mgmt["iac/role"] == "mgmt" && output.settings.node_labels.app["iac/role"] == "svc" &&
      output.settings.placement.mgmt_selector["iac/role"] == "mgmt" && output.settings.placement.svc_selector["iac/role"] == "svc"
    )
    error_message = "배치: ${jsonencode(output.settings.placement)} 라벨: ${jsonencode(output.settings.node_labels)}"
  }
}

run "placement_shared_when_only_mgmt" {
  # mgmt 칸 노드그룹만 있으면 같은 노드 공유 (selector 없음)
  command = plan
  variables {
    eks_node_groups = {
      mgmt = { slot = "mgmt", instance_types = ["t3.large"] }
    }
  }
  assert {
    condition     = output.settings.placement.separated == false && length(output.settings.placement.mgmt_selector) == 0 && length(output.settings.placement.svc_selector) == 0
    error_message = "배치: ${jsonencode(output.settings.placement)}"
  }
}

run "role_label_code_wins" {
  # 사이트 labels에 iac/role을 넣어도 칸에 따른 코드 값이 우선, 다른 사이트 라벨은 유지
  command = plan
  variables {
    eks_node_groups = {
      mgmt = { slot = "mgmt", instance_types = ["t3.large"], labels = { "iac/role" = "svc", team = "ops" } }
      app  = { slot = "svc1", instance_types = ["t3.large"], labels = { role = "app" } }
    }
  }
  assert {
    condition     = output.settings.node_labels.mgmt["iac/role"] == "mgmt" && output.settings.node_labels.mgmt.team == "ops" && output.settings.node_labels.app.role == "app"
    error_message = "라벨: ${jsonencode(output.settings.node_labels)}"
  }
}

run "mgmt_taint_and_addon_pinning_when_separated" {
  # 분리: 관리 노드에만 taint CriticalAddonsOnly, 서비스 노드는 사이트 taint만.
  # 관리용 addon(Deployment)은 pin 위치에 nodeSelector + toleration, DaemonSet(fluent-bit)은 넣지 않음. 사이트 설정과 같은 위치에서 합침
  command = plan
  variables {
    eks_addon_configs = { "aws-ebs-csi-driver" = "{\"controller\":{\"replicaCount\":1}}" }
  }
  assert {
    condition = (
      length([for t in output.settings.node_taints.mgmt : t if t.key == "CriticalAddonsOnly" && t.effect == "NO_SCHEDULE"]) == 1 &&
      length([for t in output.settings.node_taints.app : t if t.key == "CriticalAddonsOnly"]) == 0 &&
      length([for t in output.settings.node_taints.app : t if t.key == "role"]) == 1
    )
    error_message = "taint: ${jsonencode(output.settings.node_taints)}"
  }
  assert {
    condition = (
      jsondecode(output.settings.configs["coredns"]).nodeSelector["iac/role"] == "mgmt" &&
      jsondecode(output.settings.configs["coredns"]).tolerations[0].key == "CriticalAddonsOnly" &&
      jsondecode(output.settings.configs["aws-ebs-csi-driver"]).controller.nodeSelector["iac/role"] == "mgmt" &&
      jsondecode(output.settings.configs["aws-ebs-csi-driver"]).controller.replicaCount == 1 &&
      jsondecode(output.settings.configs["cert-manager"]).webhook.nodeSelector["iac/role"] == "mgmt" &&
      jsondecode(output.settings.configs["metrics-server"]).nodeSelector["iac/role"] == "mgmt" &&
      jsondecode(output.settings.configs["amazon-cloudwatch-observability"]).manager.nodeSelector["iac/role"] == "mgmt" &&
      jsondecode(output.settings.configs["amazon-cloudwatch-observability"]).containerLogs.enabled == false &&
      !can(jsondecode(output.settings.configs["fluent-bit"]).nodeSelector)
    )
    error_message = "addon 배치: ${jsonencode(output.settings.configs)}"
  }
  assert {
    condition     = output.settings.placement.mgmt_tolerations[0].key == "CriticalAddonsOnly" && output.settings.placement.mgmt_taint == "CriticalAddonsOnly=true:NoSchedule"
    error_message = "계약 배치: ${jsonencode(output.settings.placement)}"
  }
}

run "no_taint_or_pinning_when_shared" {
  # mgmt 노드그룹만: taint·nodeSelector·toleration 모두 없음 (addon 기본 설정 그대로)
  command = plan
  variables {
    eks_node_groups = {
      mgmt = { slot = "mgmt", instance_types = ["t3.large"] }
    }
  }
  assert {
    condition = (
      length(output.settings.node_taints.mgmt) == 0 &&
      !contains(keys(output.settings.configs), "coredns") &&
      !contains(keys(output.settings.configs), "metrics-server") &&
      length(output.settings.placement.mgmt_tolerations) == 0
    )
    error_message = "공유: taint ${jsonencode(output.settings.node_taints)} configs ${jsonencode(keys(output.settings.configs))}"
  }
}
