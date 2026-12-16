############################################################
# EKS 노드그룹 <np>-ng-<키>-01 (managed node group + launch template 전용)
#   노드 역할 <np>-role-ng<키>-01 : AmazonEKSWorkerNodePolicy, ECR 읽기, SSM, CloudWatch Agent (EC2 공통 필수) + 로그 그룹 생성 거부
#                                   VPC CNI 권한은 노드 역할에 두지 않음 (vpc-cni Pod Identity 역할)
#   노드 SG <np>-sg-ng<키>-01     : 사이트 규칙만 (src/<키>.sg_rules.csv, sg 열: node). 노드에는 EKS 클러스터 SG도 같이 붙음
#   launch template <np>-lt-ng<키>-01 : SG, 루트 디스크(ebs 키 암호화, 노드와 함께 삭제), IMDSv2 + hop limit, 태그
#   AMI
#     ami_id를 주면 (custom, 최우선) : launch template에 AMI + nodeadm user_data (클러스터 주소·CA·서비스 대역, 라벨·taint)
#     없으면 (EKS 최적화 AL2023)    : 클러스터 버전의 최신 release_version (AWS 공개 파라미터). AWS가 새 AMI를 내면 다음 apply 때 노드 순차 교체
############################################################
locals {
  c             = var.common
  np            = local.c.np
  site          = local.c.site
  resource_tags = local.c.resource_tags
  key           = "ng${var.node_group}"
  ng_name       = "${local.np}-ng-${var.node_group}-01"
  custom_ami    = var.config.ami_id != null

  ami_type   = local.custom_ami ? "CUSTOM" : (var.config.architecture == "arm64" ? "AL2023_ARM_64_STANDARD" : "AL2023_x86_64_STANDARD")
  arch_param = var.config.architecture == "arm64" ? "arm64" : "x86_64"
}

data "aws_partition" "current" {}

# EKS 최적화 AMI 최신 버전 (custom AMI가 아닐 때)
data "aws_ssm_parameter" "release_version" {
  count = local.custom_ami ? 0 : 1
  name  = "/aws/service/eks/optimized-ami/${var.cluster.version}/amazon-linux-2023/${local.arch_param}/standard/recommended/release_version"
}

data "aws_ami" "custom" {
  count = local.custom_ami ? 1 : 0
  filter {
    name   = "image-id"
    values = [var.config.ami_id]
  }
}

############################################################
# 노드 역할
############################################################
module "role" {
  source = "../../../aws-iac-terraform-module/module/security/aws-iam-workload/role"

  name               = "${local.np}-role-${local.key}-01"
  description        = "EKS node role for ${local.ng_name}"
  assume_role_policy = templatefile("${path.module}/policies/ec2-trust.json.tftpl", {})

  common_tags   = var.common_tags
  resource_tags = local.resource_tags
  site          = local.site
  stack         = var.name
  key_target    = local.key
}

module "role_policy" {
  source = "../../../aws-iac-terraform-module/module/security/aws-iam-workload/role-policy-attachment"

  role_name = module.role.name
  policy_arns = {
    worker           = "arn:${data.aws_partition.current.partition}:iam::aws:policy/AmazonEKSWorkerNodePolicy"
    ecr              = "arn:${data.aws_partition.current.partition}:iam::aws:policy/AmazonEC2ContainerRegistryPullOnly"
    ssm              = "arn:${data.aws_partition.current.partition}:iam::aws:policy/AmazonSSMManagedInstanceCore"
    cloudwatch_agent = "arn:${data.aws_partition.current.partition}:iam::aws:policy/CloudWatchAgentServerPolicy"
  }
}

module "role_policy_logs_guard" {
  source = "../../../aws-iac-terraform-module/module/security/aws-iam-workload/role-policy"

  role_name = module.role.name
  policies = {
    "${local.np}-${local.key}-logs-guard" = templatefile("${path.module}/policies/logs-guard.json.tftpl", {})
  }
}

############################################################
# 노드 SG (사이트 규칙만)
############################################################
module "sg" {
  source = "../../../aws-iac-terraform-module/module/security/aws-securitygroup-workload/security-group"

  name        = "${local.np}-sg-${local.key}-01"
  description = "${local.ng_name} nodes (rules from eks-nodegroup/src/${var.node_group}.sg_rules.csv)"
  vpc_id      = local.c.network.base.vpc_id

  common_tags   = var.common_tags
  resource_tags = local.resource_tags
  site          = local.site
  stack         = var.name
  key_target    = local.key
}

locals {
  sg_rules_csv_file = "${path.module}/src/${var.node_group}.sg_rules.csv"
  sg_rules_csv      = var.sg_rules_csv != null ? var.sg_rules_csv : module.sg_rules_csv_src.content
}

module "sg_rules_csv" {
  source              = "../../../aws-iac-terraform-module/module/_sg_rules_csv"
  base_signatures     = []
  base_weights        = {}
  prefix_list_weights = try(local.c.network.routing.prefix_list_max_entries, {})
  rule_limit          = var.sg_rule_limit
  source_name         = "eks-nodegroup/src/${basename(module.sg_rules_csv_src.path)}"

  csv             = local.sg_rules_csv
  sg_ids          = { node = module.sg.securitygroup_id }
  source_sg_ids   = { cluster = var.cluster.cluster_security_group_id }
  prefix_list_ids = local.c.network.routing.prefix_list_ids
}

module "sg_ingress" {
  source = "../../../aws-iac-terraform-module/module/security/aws-securitygroup-workload/ingress-rule"
  rules  = module.sg_rules_csv.ingress
}

module "sg_egress" {
  source = "../../../aws-iac-terraform-module/module/security/aws-securitygroup-workload/egress-rule"
  rules  = module.sg_rules_csv.egress
}

############################################################
# launch template
############################################################
locals {
  # 노드 라벨: 사이트 labels + 코드 라벨(iac/role, 코드 값 우선)
  labels = merge(var.config.labels, var.role_labels)
  # taint: 사이트 taints + 코드 taint (같은 key는 코드 값)
  taints      = concat([for t in var.config.taints : t if !contains([for r in var.role_taints : r.key], t.key)], var.role_taints)
  node_labels = merge(local.labels, { "eks.amazonaws.com/nodegroup" = local.ng_name })
  # custom AMI: nodeadm 설정 (AL2023 계열). 라벨·taint도 여기서 kubelet에 넘김
  user_data = local.custom_ami ? base64encode(templatefile("${path.module}/src/nodeadm.yaml.tftpl", {
    cluster_name = var.cluster.ready_name
    endpoint     = var.cluster.endpoint
    ca           = var.cluster.certificate_authority
    service_cidr = var.cluster.service_ipv4_cidr
    labels       = join(",", [for k in sort(keys(local.node_labels)) : "${k}=${local.node_labels[k]}"])
    taints       = join(",", [for t in local.taints : "${t.key}=${coalesce(t.value, "")}:${replace(title(lower(replace(t.effect, "_", " "))), " ", "")}"])
  })) : null
  root_device = local.custom_ami ? data.aws_ami.custom[0].root_device_name : "/dev/xvda"
}

module "launch_template" {
  source = "../../../aws-iac-terraform-module/module/computing/aws-lt-workload/launch-template"

  name                                 = "${local.np}-lt-${local.key}-01"
  description                          = "${local.ng_name} nodes"
  image_id                             = var.config.ami_id
  instance_type                        = null # 노드그룹 instance_types
  vpc_security_group_ids               = [var.cluster.cluster_security_group_id, module.sg.securitygroup_id]
  user_data                            = local.user_data
  metadata_hop_limit                   = var.config.metadata_hop_limit
  disable_api_termination              = false
  instance_initiated_shutdown_behavior = null # managed node group에서 지정 불가
  instance_name                        = "${local.np}-ec2-${local.key}"
  tag_specification_types              = ["instance", "volume", "network-interface"]

  block_device_mappings = [{
    device_name           = local.root_device
    volume_size           = var.config.disk_size
    volume_type           = "gp3"
    encrypted             = true
    kms_key_id            = var.ebs_kms_key_arn
    delete_on_termination = true
  }]

  common_tags   = var.common_tags
  resource_tags = local.resource_tags
  site          = local.site
  stack         = var.name
  key_target    = local.key
}

############################################################
# 노드그룹
############################################################
module "node_group" {
  source = "../../../aws-iac-terraform-module/module/container/aws-eks-workload/node-group"

  cluster_name  = var.cluster.ready_name
  name          = local.ng_name
  node_role_arn = length(module.role_policy.policy_arns) > 0 ? module.role.arn : module.role.arn # 정책 연결 뒤에 노드그룹
  subnet_ids    = [for az in local.c.azs : local.c.ng_subnet_ids[var.node_group][az] if contains(keys(local.c.ng_subnet_ids[var.node_group]), az)]

  ami_type                   = local.ami_type
  release_version            = local.custom_ami ? null : nonsensitive(data.aws_ssm_parameter.release_version[0].insecure_value)
  kubernetes_version         = var.cluster.version
  capacity_type              = var.config.capacity_type
  instance_types             = var.config.instance_types
  labels                     = local.labels
  taints                     = local.taints
  launch_template_id         = module.launch_template.id
  launch_template_version    = tostring(module.launch_template.latest_version)
  min_size                   = var.config.min_size
  desired_size               = var.config.desired_size
  max_size                   = var.config.max_size
  max_unavailable_percentage = var.config.max_unavailable

  common_tags   = var.common_tags
  resource_tags = local.resource_tags
  site          = local.site
  stack         = var.name
  key_target    = local.key
}

############################################################
# 노드 수 검사 값: VPC CNI가 노드마다 잡을 수 있는 최대 IP (ENI 수 × ENI당 IP, warm pool 포함 최악) × max_size ≤ 서브넷 IP 합
############################################################
data "aws_ec2_instance_type" "this" {
  for_each      = toset(var.config.instance_types)
  instance_type = each.value
}

locals {
  ips_per_node = { for t, d in data.aws_ec2_instance_type.this : t => d.maximum_network_interfaces * d.maximum_ipv4_addresses_per_interface }
  worst_ips    = max(values(local.ips_per_node)...)
  subnet_ips   = sum(concat([0], values(lookup(local.c.ng_usable_ips, var.node_group, {}))))
  max_nodes    = floor(local.subnet_ips / local.worst_ips)
}

# 환경별 파일: <이름>.<environment>.csv → 없으면 <이름>.csv (deployment/csv-file)
module "sg_rules_csv_src" {
  source      = "../csv-file"
  path        = local.sg_rules_csv_file
  environment = var.environment
}
