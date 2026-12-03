############################################################
# 04-eks
#   EKS 클러스터 하나 (프로젝트당) + 노드그룹 + addon (state 하나)
#   - eks-common    : 노드 서브넷(태그 Use-eks-<노드그룹> → 내부 대역 EKS 칸), EKS 키, 클러스터 역할·SG, 로그 그룹, Pod Identity 역할
#   - eks-cluster   : 클러스터, OIDC(IRSA), access entry(클러스터 관리자), 노드보다 먼저 깔 addon (vpc-cni, kube-proxy, pod-identity-agent)
#   - eks-nodegroup : 노드그룹마다 노드 역할·SG·launch template·노드그룹
#   - eks-addons    : 나머지 addon, Network Flow Monitor, EKS 관리 서버 kubeconfig
#   읽는 값: /iac/<site>/01-network/*, /iac/<site>/02-shared/shared (백업 태그), /iac/<site>/03-compute/ec2 (eksadm),
#            /iac/_account/00-bootstrap/kms (logs, ebs 키)
#   결과는 /iac/<site>/04-eks/cluster (05-pod가 읽음)
############################################################

locals {
  network_bundles = ["base", "subnets", "routing", "endpoints", "dns"]
  enabled         = var.eks_cluster != null
}

data "aws_partition" "current" {}
data "aws_region" "current" {}
data "aws_caller_identity" "current" {}

# Terraform 실행 역할 (assumed-role 세션 → 역할 ARN). 클러스터 관리자로 등록 (05-pod가 Kubernetes 리소스를 만듦)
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

# 03-opensearch 컬렉션 (eks_logs_to_opensearch = true일 때만 읽음. 없으면 ParameterNotFound로 plan 실패 → 03-opensearch를 먼저 배포)
data "aws_ssm_parameter" "opensearch" {
  count = local.enabled && var.eks_logs_to_opensearch ? 1 : 0
  name  = "/iac/${var.site}/03-opensearch/opensearch"
}

locals {
  network       = { for k, p in data.aws_ssm_parameter.network : k => jsondecode(p.insecure_value) }
  shared        = try(jsondecode(data.aws_ssm_parameter.shared[0].insecure_value), {})
  compute       = try(jsondecode(data.aws_ssm_parameter.compute[0].insecure_value), {})
  bootstrap_kms = try(jsondecode(data.aws_ssm_parameter.bootstrap_kms[0].insecure_value), {})
  logs_kms_key  = try(local.bootstrap_kms.key_arns.logs, null)
  ebs_kms_key   = try(local.bootstrap_kms.key_arns.ebs, null)
  eksadm        = try(local.compute.eksadm, null)
  opensearch    = try(jsondecode(data.aws_ssm_parameter.opensearch[0].insecure_value), null)
  # OpenSearch 전송: 켜고, fluent-bit addon이 있고, 03-opensearch 값이 있을 때
  os_enabled      = local.enabled && var.eks_logs_to_opensearch && contains(keys(local.addons_enabled), "fluent-bit") && local.opensearch != null
  backup_tag_keys = try(local.shared.backup_tag_keys, {})
  backup_tags     = local.enabled ? { for p in var.eks_cluster.backup_plans : lookup(local.backup_tag_keys, p, "Backup-${p}") => "true" } : {}

  # 켜진 addon의 Pod Identity 역할 (역할 키 → 설정)
  pod_roles = merge([
    for n, v in local.addons_enabled : {
      for rk, r in try(local.addon_catalog[n].roles, {}) : rk => {
        policy_arns = concat(r.policies, lookup(var.eks_addon_policy_arns, rk, []))
        template    = try(r.template, null)
      }
    }
  ]...)
}

module "eks_common" {
  source = "../deployment/eks-common"
  count  = local.enabled ? 1 : 0

  network                = local.network
  cluster_key            = var.eks_cluster.key
  node_groups            = { for k, v in var.eks_node_groups : k => v.slot }
  eksadm                 = local.eksadm
  log_namespaces         = var.eks_log_namespaces
  pod_logs               = contains(keys(local.addons_enabled), "fluent-bit")
  container_insights     = contains(keys(local.addons_enabled), "amazon-cloudwatch-observability")
  log_retention_days     = var.eks_cluster.log_retention_days
  logs_kms_key_arn       = local.logs_kms_key
  ebs_kms_key_arn        = local.ebs_kms_key
  pod_roles              = local.pod_roles
  opensearch_arn         = local.os_enabled ? local.opensearch.arn : null
  central_kms_key_arns   = var.central_kms_key_arns
  kms_key_administrators = var.kms_key_administrators
  protect_kms_keys       = local.protect.kms_keys
  common_tags            = var.common_tags
}

############################################################
# addon 버전·설정
#   버전: CSV 값, 빈칸이면 클러스터 버전의 EKS 기본 버전 (AWS가 기본 버전을 바꾸면 apply 때 따라감)
#   설정: eks_addon_configs + 코드가 정하는 값 (addon_code_configs, 코드 값 우선)
############################################################
data "aws_eks_addon_version" "default" {
  for_each           = local.enabled ? { for n, v in local.addons_enabled : n => v if v == null } : {}
  addon_name         = each.key
  kubernetes_version = var.eks_cluster.kubernetes_version
  most_recent        = false
}

locals {
  addon_versions = { for n, v in local.addons_enabled : n => v != null ? v : try(data.aws_eks_addon_version.default[n].version, null) }

  addon_configs = {
    for n, v in local.addons_enabled : n => (
      contains(keys(local.addon_code_configs), n) || contains(keys(local.addon_default_configs), n) || contains(keys(var.eks_addon_configs), n) || contains(keys(local.addon_placement_configs), n) ?
      jsonencode(merge(lookup(local.addon_default_configs, n, {}), try(jsondecode(var.eks_addon_configs[n]), {}), lookup(local.addon_placement_configs, n, {}), lookup(local.addon_code_configs, n, {}))) : null
    )
  }

  addon_inputs = !local.enabled ? {} : {
    for n, v in local.addons_enabled : n => {
      version              = local.addon_versions[n]
      configuration_values = local.addon_configs[n]
      pod_identity = [
        for rk, r in try(local.addon_catalog[n].roles, {}) : { service_account = r.sa, role_arn = module.eks_common[0].contract.pod_role_arns[rk] } if !try(r.separate, false)
      ]
      # addon이 연결 파라미터를 받지 않으면 따로 연결 (eks-addons pod-identity-association)
      pod_identity_separate = [
        for rk, r in try(local.addon_catalog[n].roles, {}) : { namespace = local.addon_catalog[n].namespace, service_account = r.sa, role_arn = module.eks_common[0].contract.pod_role_arns[rk] } if try(r.separate, false)
      ]
      after = try(local.addon_catalog[n].after, [])
    }
  }
}

############################################################
# 클러스터 → 노드그룹 → 나머지 addon
############################################################
locals {
  cluster_admins = local.enabled ? {
    for arn in distinct(compact(concat(
      [data.aws_iam_session_context.current.issuer_arn],
      [try(local.eksadm.role_arn, null)],
      var.eks_cluster.admin_role_arns,
    ))) : substr(sha1(arn), 0, 8) => arn
  } : {}
}

module "eks_cluster" {
  source = "../deployment/eks-cluster"
  count  = local.enabled ? 1 : 0

  common                 = module.eks_common[0].contract
  kubernetes_version     = var.eks_cluster.kubernetes_version
  service_ipv4_cidr      = var.eks_cluster.service_ipv4_cidr
  support_type           = var.eks_cluster.support_type
  endpoint_public_access = var.eks_cluster.endpoint_public_access
  public_access_cidrs    = var.eks_cluster.public_access_cidrs
  deletion_protection    = local.protect.eks
  cluster_admins         = local.cluster_admins
  backup_tags            = local.backup_tags
  addons                 = { for n, a in local.addon_inputs : n => { version = a.version, configuration_values = a.configuration_values, pod_identity = a.pod_identity } if local.addon_catalog[n].phase == "base" }
  common_tags            = var.common_tags
}

module "eks_nodegroup" {
  source   = "../deployment/eks-nodegroup"
  for_each = local.enabled ? var.eks_node_groups : {}

  common      = module.eks_common[0].contract
  node_group  = each.key
  config      = each.value
  role_labels = { (local.role_label_key) = local.node_roles[each.key] }
  role_taints = local.role_taints[each.key]
  cluster = {
    ready_name                = module.eks_cluster[0].ready_cluster_name
    version                   = module.eks_cluster[0].cluster.version
    endpoint                  = module.eks_cluster[0].cluster.endpoint
    certificate_authority     = module.eks_cluster[0].cluster.certificate_authority
    service_ipv4_cidr         = module.eks_cluster[0].cluster.service_ipv4_cidr
    cluster_security_group_id = module.eks_cluster[0].cluster.cluster_security_group_id
  }
  ebs_kms_key_arn = local.ebs_kms_key
  common_tags     = var.common_tags
}

module "eks_addons" {
  source = "../deployment/eks-addons"
  count  = local.enabled ? 1 : 0

  common             = module.eks_common[0].contract
  cluster            = module.eks_cluster[0].cluster
  ready_cluster_name = length(module.eks_nodegroup) > 0 ? one(distinct([for k, m in module.eks_nodegroup : m.ready_cluster_name])) : module.eks_cluster[0].ready_cluster_name
  addons             = { for n, a in local.addon_inputs : n => a if local.addon_catalog[n].phase == "node" }

  network_flow_monitor = contains(keys(local.addons_enabled), "aws-network-flow-monitoring-agent")
  kubeconfig           = true
  common_tags          = var.common_tags
}

############################################################
# 결과: /iac/<site>/04-eks/cluster (05-pod가 읽음)
############################################################
locals {
  cluster_contract = local.enabled ? merge(module.eks_cluster[0].cluster, {
    node_groups = { for k, m in module.eks_nodegroup : k => merge(m.node_group, { role = local.node_roles[k] }) }
    placement   = local.placement
    addons      = merge(module.eks_cluster[0].addons, module.eks_addons[0].addons)
    log_groups  = module.eks_common[0].contract.log_groups
    pod_roles   = module.eks_common[0].contract.pod_role_arns
    kubeconfig  = module.eks_addons[0].kubeconfig
  }) : null
}

module "contract" {
  source = "../../aws-iac-terraform-module/module/management/aws-ssm-parameter-workload"
  count  = local.enabled ? 1 : 0

  path_prefix = "/iac/${var.site}/04-eks"
  description = "04-eks 묶음 (클러스터 주소·CA·OIDC·노드그룹·addon·Pod Identity 역할)"
  parameters = {
    cluster = local.cluster_contract
  }

  common_tags = var.common_tags
  site        = var.site
  stack       = "04-eks"
  key_target  = "contract"
}
