############################################################
# 05-eks-node (노드)
#   EKS 노드그룹 + 노드 뒤에 까는 addon + 로그 (state 하나). 클러스터·base addon은 04-eks
#   - eks-node-common : 노드그룹 서브넷 결정(태그 Use-eks-<노드그룹> → 04-eks 내부 대역 칸), Pod·노드·Container Insights 로그 그룹
#   - eks-pod-roles   : addon Pod Identity 역할
#   - eks-nodegroup   : 노드그룹마다 노드 역할·SG·launch template·노드그룹 (라벨 iac/role, 관리 노드 taint: placement.tf)
#   - eks-addons      : 나머지 addon, Network Flow Monitor, EKS 관리 서버 kubeconfig
#   읽는 값: /iac/<site>/04-eks/cluster, /iac/<site>/01-network/*, /iac/<site>/03-compute/ec2 (eksadm kubeconfig),
#            /iac/<site>/03-opensearch/opensearch (eks_logs_to_opensearch), /iac/_account/00-bootstrap/kms (logs, ebs 키)
#   결과는 /iac/<site>/05-eks-node/nodes (06-eks-pod가 읽음)
#   노드그룹은 tfvars eks_node_groups 또는 src/node_groups.csv, addon은 src/addons.csv
############################################################

locals {
  network_bundles = ["base", "subnets", "routing", "endpoints", "dns"]
  enabled         = length(local.node_groups) > 0
}

data "aws_partition" "current" {}
data "aws_region" "current" {}

data "aws_ssm_parameter" "network" {
  for_each = local.enabled ? toset(local.network_bundles) : toset([])
  name     = "/iac/${var.site}/01-network/${each.key}"
}

# 04-eks 클러스터 (없으면 ParameterNotFound로 plan 실패 → 04-eks를 먼저 배포)
data "aws_ssm_parameter" "cluster" {
  count = local.enabled ? 1 : 0
  name  = "/iac/${var.site}/04-eks/cluster"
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
  cluster       = try(jsondecode(data.aws_ssm_parameter.cluster[0].insecure_value), null)
  compute       = try(jsondecode(data.aws_ssm_parameter.compute[0].insecure_value), {})
  bootstrap_kms = try(jsondecode(data.aws_ssm_parameter.bootstrap_kms[0].insecure_value), {})
  logs_kms_key  = try(local.bootstrap_kms.key_arns.logs, null)
  ebs_kms_key   = try(local.bootstrap_kms.key_arns.ebs, null)
  eksadm        = try(local.compute.eksadm, null)
  opensearch    = try(jsondecode(data.aws_ssm_parameter.opensearch[0].insecure_value), null)
  # OpenSearch 전송: 켜고, fluent-bit addon이 있고, 03-opensearch 값이 있을 때
  os_enabled = local.enabled && var.eks_logs_to_opensearch && contains(keys(local.addons_enabled), "fluent-bit") && local.opensearch != null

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

module "eks_node_common" {
  source = "../deployment/eks-node-common"
  count  = local.enabled ? 1 : 0

  network            = local.network
  cluster            = local.cluster
  node_groups        = { for k, v in local.node_groups : k => v.slot }
  eksadm             = local.eksadm
  log_namespaces     = var.eks_log_namespaces
  pod_logs           = contains(keys(local.addons_enabled), "fluent-bit")
  container_insights = contains(keys(local.addons_enabled), "amazon-cloudwatch-observability")
  log_retention_days = var.eks_log_retention_days
  logs_kms_key_arn   = local.logs_kms_key
  common_tags        = var.common_tags
}

module "eks_pod_roles" {
  source = "../deployment/eks-pod-roles"
  count  = local.enabled ? 1 : 0

  np              = local.network.base.name_prefix
  site            = local.network.base.site
  resource_tags   = local.network.base.resource_tags
  cluster_name    = local.cluster.cluster_name
  pod_roles       = local.pod_roles
  log_group_arns  = module.eks_node_common[0].pod_log_group_arns
  ebs_kms_key_arn = local.ebs_kms_key
  private_zone_id = try(local.network.dns.private_zone_id, null)
  opensearch_arn  = local.os_enabled ? local.opensearch.arn : null
  common_tags     = var.common_tags
}

############################################################
# addon 버전·설정
#   버전: CSV 값, 빈칸이면 클러스터 버전의 EKS 기본 버전 (AWS가 기본 버전을 바꾸면 apply 때 따라감)
#   설정: eks_addon_configs + 배치(placement.tf) + 코드가 정하는 값 (addon_code_configs, 코드 값 우선)
############################################################
data "aws_eks_addon_version" "default" {
  for_each           = local.enabled ? { for n, v in local.addons_enabled : n => v if v == null } : {}
  addon_name         = each.key
  kubernetes_version = local.cluster.version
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
        for rk, r in try(local.addon_catalog[n].roles, {}) : { service_account = r.sa, role_arn = module.eks_pod_roles[0].role_arns[rk] } if !try(r.separate, false)
      ]
      # addon이 연결 파라미터를 받지 않으면 따로 연결 (eks-addons pod-identity-association)
      pod_identity_separate = [
        for rk, r in try(local.addon_catalog[n].roles, {}) : { namespace = local.addon_catalog[n].namespace, service_account = r.sa, role_arn = module.eks_pod_roles[0].role_arns[rk] } if try(r.separate, false)
      ]
      after = try(local.addon_catalog[n].after, [])
    }
  }
}

############################################################
# 노드그룹 → 나머지 addon (클러스터·base addon은 04-eks에서 이미 만듦)
############################################################
module "eks_nodegroup" {
  source   = "../deployment/eks-nodegroup"
  for_each = local.enabled ? local.node_groups : {}

  common      = module.eks_node_common[0].contract
  node_group  = each.key
  config      = each.value
  role_labels = { (local.role_label_key) = local.node_roles[each.key] }
  role_taints = local.role_taints[each.key]
  cluster = {
    ready_name                = local.cluster.ready_name
    version                   = local.cluster.version
    endpoint                  = local.cluster.endpoint
    certificate_authority     = local.cluster.certificate_authority
    service_ipv4_cidr         = local.cluster.service_ipv4_cidr
    cluster_security_group_id = local.cluster.cluster_security_group_id
  }
  ebs_kms_key_arn = local.ebs_kms_key
  common_tags     = var.common_tags
}

module "eks_addons" {
  source = "../deployment/eks-addons"
  count  = local.enabled ? 1 : 0

  common             = module.eks_node_common[0].contract
  cluster            = local.cluster
  ready_cluster_name = length(module.eks_nodegroup) > 0 ? one(distinct([for k, m in module.eks_nodegroup : m.ready_cluster_name])) : local.cluster.ready_name
  addons             = local.addon_inputs

  network_flow_monitor = contains(keys(local.addons_enabled), "aws-network-flow-monitoring-agent")
  kubeconfig           = true
  common_tags          = var.common_tags
}

############################################################
# 결과: /iac/<site>/05-eks-node/nodes (06-eks-pod가 읽음)
############################################################
locals {
  nodes_contract = local.enabled ? {
    cluster_name = local.cluster.cluster_name
    node_groups  = { for k, m in module.eks_nodegroup : k => merge(m.node_group, { role = local.node_roles[k] }) }
    placement    = local.placement
    addons       = merge(try(local.cluster.base_addons, {}), module.eks_addons[0].addons)
    log_groups   = module.eks_node_common[0].contract.log_groups
    pod_roles    = merge(try(local.cluster.pod_roles, {}), module.eks_pod_roles[0].role_arns)
    kubeconfig   = module.eks_addons[0].kubeconfig
  } : null
}

module "contract" {
  source = "../../aws-iac-terraform-module/module/management/aws-ssm-parameter-workload"
  count  = local.enabled ? 1 : 0

  path_prefix = "/iac/${var.site}/05-eks-node"
  description = "05-eks-node 묶음 (노드그룹·배치·addon·로그 그룹·Pod Identity 역할)"
  parameters = {
    nodes = local.nodes_contract
  }

  common_tags = var.common_tags
  site        = var.site
  stack       = "05-eks-node"
  key_target  = "contract"
}
