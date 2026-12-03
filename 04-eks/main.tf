############################################################
# 04-eks (클러스터)
#   EKS 클러스터 하나 (프로젝트당) + 노드보다 먼저 까는 addon 3개 (state 하나). 노드그룹·나머지 addon은 05-eks-node
#   - eks-common    : EKS 서브넷(내부 대역 4칸 + 라우트 테이블), 컨트롤 플레인 서브넷, EKS 키, 클러스터 역할·SG, 컨트롤 플레인 로그 그룹
#   - eks-pod-roles : vpc-cni Pod Identity 역할 (cni)
#   - eks-cluster   : 클러스터, OIDC(IRSA), access entry(클러스터 관리자), base addon (vpc-cni, kube-proxy, eks-pod-identity-agent)
#   읽는 값: /iac/<site>/01-network/*, /iac/<site>/02-shared/shared (백업 태그), /iac/<site>/03-compute/ec2 (eksadm),
#            /iac/_account/00-bootstrap/kms (logs 키)
#   결과는 /iac/<site>/04-eks/cluster (05-eks-node가 읽음)
#   클러스터 설정은 tfvars eks_cluster 또는 src/cluster.csv (cluster_csv.tf)
############################################################

locals {
  network_bundles = ["base", "subnets", "routing", "endpoints", "dns"]
  enabled         = local.eks_cluster != null
}

data "aws_partition" "current" {}
data "aws_caller_identity" "current" {}

# Terraform 실행 역할 (assumed-role 세션 → 역할 ARN). 클러스터 관리자로 등록 (06-eks-pod가 Kubernetes 리소스를 만듦)
data "aws_iam_session_context" "current" {
  arn = data.aws_caller_identity.current.arn
}

data "aws_ssm_parameter" "network" {
  for_each = local.enabled ? toset(local.network_bundles) : toset([])
  name     = "/iac/${var.site}/01-network/${each.key}"
}

data "aws_ssm_parameter" "shared" {
  count = local.enabled ? 1 : 0
  name  = "/iac/${var.site}/02-shared/shared"
}

data "aws_ssm_parameter" "compute" {
  count = local.enabled ? 1 : 0
  name  = "/iac/${var.site}/03-compute/ec2"
}

data "aws_ssm_parameter" "bootstrap_kms" {
  count = local.enabled ? 1 : 0
  name  = "/iac/_account/00-bootstrap/kms"
}

locals {
  network         = { for k, p in data.aws_ssm_parameter.network : k => jsondecode(p.insecure_value) }
  shared          = try(jsondecode(data.aws_ssm_parameter.shared[0].insecure_value), {})
  compute         = try(jsondecode(data.aws_ssm_parameter.compute[0].insecure_value), {})
  bootstrap_kms   = try(jsondecode(data.aws_ssm_parameter.bootstrap_kms[0].insecure_value), {})
  logs_kms_key    = try(local.bootstrap_kms.key_arns.logs, null)
  eksadm          = try(local.compute.eksadm, null)
  backup_tag_keys = try(local.shared.backup_tag_keys, {})
  backup_tags     = local.enabled ? { for p in local.eks_cluster.backup_plans : lookup(local.backup_tag_keys, p, "Backup-${p}") => "true" } : {}

  p = "arn:${data.aws_partition.current.partition}:iam::aws:policy"
  # 노드보다 먼저 까는 addon (노드가 Ready가 되는 데 필요). 버전은 eks_cluster(cluster.csv), 비우면 클러스터 버전의 기본 버전
  base_addons = {
    "vpc-cni"                = { version = try(local.eks_cluster.vpc_cni_version, null), role = "cni", sa = "aws-node" }
    "kube-proxy"             = { version = try(local.eks_cluster.kube_proxy_version, null), role = null, sa = null }
    "eks-pod-identity-agent" = { version = try(local.eks_cluster.pod_identity_agent_version, null), role = null, sa = null }
  }
}

module "eks_common" {
  source = "../deployment/eks-common"
  count  = local.enabled ? 1 : 0

  network                  = local.network
  cluster_key              = local.eks_cluster.key
  control_plane_node_group = local.eks_cluster.control_plane_node_group
  eksadm                   = local.eksadm
  log_retention_days       = local.eks_cluster.log_retention_days
  logs_kms_key_arn         = local.logs_kms_key
  central_kms_key_arns     = var.central_kms_key_arns
  kms_key_administrators   = var.kms_key_administrators
  protect_kms_keys         = local.protect.kms_keys
  common_tags              = var.common_tags
}

module "eks_pod_roles" {
  source = "../deployment/eks-pod-roles"
  count  = local.enabled ? 1 : 0

  np            = local.network.base.name_prefix
  site          = local.network.base.site
  resource_tags = local.network.base.resource_tags
  cluster_name  = module.eks_common[0].contract.cluster_name
  pod_roles     = { cni = { policy_arns = ["${local.p}/AmazonEKS_CNI_Policy"] } }
  common_tags   = var.common_tags
}

############################################################
# base addon 버전: 정하지 않았으면 클러스터 버전의 EKS 기본 버전 (AWS가 기본 버전을 바꾸면 apply 때 따라감)
############################################################
data "aws_eks_addon_version" "default" {
  for_each           = local.enabled ? { for n, a in local.base_addons : n => a if a.version == null } : {}
  addon_name         = each.key
  kubernetes_version = local.eks_cluster.kubernetes_version
  most_recent        = false
}

locals {
  # 컨트롤 플레인 서브넷이 AZ마다 있어야 클러스터를 만듦. 없으면 만들지 않고 output control_plane_check가 이유를 보여 주며 막음
  cluster_ready = local.enabled && length(try(module.eks_common[0].cp_missing_azs, ["x"])) == 0

  cluster_admins = local.enabled ? {
    for arn in distinct(compact(concat(
      [data.aws_iam_session_context.current.issuer_arn],
      [try(local.eksadm.role_arn, null)],
      local.eks_cluster.admin_role_arns,
    ))) : substr(sha1(arn), 0, 8) => arn
  } : {}

  base_addon_inputs = !local.enabled ? {} : {
    for n, a in local.base_addons : n => {
      version              = a.version != null ? a.version : try(data.aws_eks_addon_version.default[n].version, null)
      configuration_values = null
      pod_identity         = a.role == null ? [] : [{ service_account = a.sa, role_arn = module.eks_pod_roles[0].role_arns[a.role] }]
    }
  }
}

module "eks_cluster" {
  source = "../deployment/eks-cluster"
  count  = local.cluster_ready ? 1 : 0

  common                 = module.eks_common[0].contract
  kubernetes_version     = local.eks_cluster.kubernetes_version
  service_ipv4_cidr      = local.eks_cluster.service_ipv4_cidr
  support_type           = local.eks_cluster.support_type
  endpoint_public_access = local.eks_cluster.endpoint_public_access
  public_access_cidrs    = local.eks_cluster.public_access_cidrs
  deletion_protection    = local.protect.eks
  cluster_admins         = local.cluster_admins
  backup_tags            = local.backup_tags
  addons                 = local.base_addon_inputs
  common_tags            = var.common_tags
}

############################################################
# 결과: /iac/<site>/04-eks/cluster (05-eks-node가 읽음)
############################################################
locals {
  cluster_contract = local.cluster_ready ? merge(module.eks_cluster[0].cluster, {
    key                  = local.eks_cluster.key
    cluster_key          = local.eks_cluster.key
    cluster_name         = module.eks_cluster[0].cluster.name
    ready_name           = module.eks_cluster[0].ready_cluster_name # base addon까지 만든 뒤의 이름 (노드그룹이 받음)
    kms_key_arn          = module.eks_common[0].contract.kms_key_arn
    base_addons          = module.eks_cluster[0].addons
    pod_roles            = module.eks_pod_roles[0].role_arns
    control_plane_logs   = module.eks_common[0].contract.log_groups
    slot_subnet_ids      = module.eks_common[0].contract.slot_subnet_ids
    slot_subnet_cidrs    = module.eks_common[0].contract.slot_subnet_cidrs
    slot_usable_ips      = module.eks_common[0].contract.slot_usable_ips
    control_plane_tagged = module.eks_common[0].contract.control_plane_tagged
    eksadm               = local.eksadm
  }) : null
}

module "contract" {
  source = "../../aws-iac-terraform-module/module/management/aws-ssm-parameter-workload"
  count  = local.cluster_ready ? 1 : 0

  path_prefix = "/iac/${var.site}/04-eks"
  description = "04-eks 묶음 (클러스터 주소·CA·OIDC·base addon·EKS 서브넷 칸)"
  parameters = {
    cluster = local.cluster_contract
  }

  common_tags = var.common_tags
  site        = var.site
  stack       = "04-eks"
  key_target  = "contract"
}
