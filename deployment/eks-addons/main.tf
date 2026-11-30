############################################################
# 노드가 있어야 하는 addon + Network Flow Monitor + EKS 관리 서버 kubeconfig
#   1차: after가 없는 addon (노드그룹 뒤: ready_cluster_name)
#   2차: after가 있는 addon (예: adot는 cert-manager 뒤) → 1차 addon 출력의 클러스터 이름을 받음
############################################################
locals {
  c             = var.common
  np            = local.c.np
  site          = local.c.site
  resource_tags = local.c.resource_tags

  tier1 = { for k, a in var.addons : k => a if length(a.after) == 0 }
  tier2 = { for k, a in var.addons : k => a if length(a.after) > 0 }

  tier1_cluster_name = length(module.addon) > 0 ? one(distinct([for k, m in module.addon : m.cluster_name])) : var.ready_cluster_name

  # 따로 만드는 Pod Identity 연결 (addon 이름|namespace|서비스 계정 → 설정)
  separate = merge([
    for k, a in var.addons : { for p in a.pod_identity_separate : "${k}|${p.namespace}|${p.service_account}" => merge(p, { addon = k }) }
  ]...)
  # 연결이 있는 addon은 연결 뒤에 만듦 (Pod가 처음 뜰 때 자격 증명 설정이 들어가도록)
  addon_cluster_name = {
    for k, a in var.addons : k => (
      length(a.pod_identity_separate) > 0 ? one(distinct([for sk, m in module.pod_identity : m.cluster_name if local.separate[sk].addon == k])) : null
    )
  }
}

data "aws_caller_identity" "current" {}
data "aws_region" "current" {}
data "aws_partition" "current" {}

module "pod_identity" {
  source   = "../../../aws-iac-terraform-module/module/container/aws-eks-workload/pod-identity-association"
  for_each = local.separate

  cluster_name    = var.ready_cluster_name
  namespace       = each.value.namespace
  service_account = each.value.service_account
  role_arn        = each.value.role_arn

  common_tags   = var.common_tags
  resource_tags = local.resource_tags
  site          = local.site
  stack         = var.name
  key_target    = "eks${local.c.cluster_key}_${replace(each.value.addon, "-", "_")}"
}

module "addon" {
  source   = "../../../aws-iac-terraform-module/module/container/aws-eks-workload/addon"
  for_each = local.tier1

  cluster_name              = coalesce(local.addon_cluster_name[each.key], var.ready_cluster_name)
  addon_name                = each.key
  addon_version             = each.value.version
  configuration_values      = each.value.configuration_values
  pod_identity_associations = each.value.pod_identity

  common_tags   = var.common_tags
  resource_tags = local.resource_tags
  site          = local.site
  stack         = var.name
  key_target    = "eks${local.c.cluster_key}_${replace(each.key, "-", "_")}"
}

module "addon_after" {
  source   = "../../../aws-iac-terraform-module/module/container/aws-eks-workload/addon"
  for_each = local.tier2

  cluster_name              = coalesce(local.addon_cluster_name[each.key], local.tier1_cluster_name)
  addon_name                = each.key
  addon_version             = each.value.version
  configuration_values      = each.value.configuration_values
  pod_identity_associations = each.value.pod_identity

  common_tags   = var.common_tags
  resource_tags = local.resource_tags
  site          = local.site
  stack         = var.name
  key_target    = "eks${local.c.cluster_key}_${replace(each.key, "-", "_")}"
}

############################################################
# Network Flow Monitor: 계정 범위 + 이 VPC 모니터 (agent addon이 보낸 TCP 흐름 지표를 봄)
############################################################
module "nfm_scope" {
  source = "../../../aws-iac-terraform-module/module/monitor_log/aws-networkflowmonitor-workload/scope"
  count  = var.network_flow_monitor ? 1 : 0

  name       = "${local.np}-nfmscope-main-01"
  account_id = data.aws_caller_identity.current.account_id
  region     = data.aws_region.current.region

  common_tags   = var.common_tags
  resource_tags = local.resource_tags
  site          = local.site
  stack         = var.name
  key_target    = "nfm"
}

module "nfm_monitor" {
  source = "../../../aws-iac-terraform-module/module/monitor_log/aws-networkflowmonitor-workload/monitor"
  count  = var.network_flow_monitor ? 1 : 0

  name      = "${local.np}-nfm-eks${local.c.cluster_key}-01"
  scope_arn = module.nfm_scope[0].arn
  local_resources = [{
    type       = "AWS::EC2::VPC"
    identifier = "arn:${data.aws_partition.current.partition}:ec2:${data.aws_region.current.region}:${data.aws_caller_identity.current.account_id}:vpc/${local.c.network.base.vpc_id}"
  }]

  common_tags   = var.common_tags
  resource_tags = local.resource_tags
  site          = local.site
  stack         = var.name
  key_target    = "nfm"
}

############################################################
# EKS 관리 서버 kubeconfig (SSM 연결)
#   공용 파일 /etc/iac/kube/config (비밀값 없음. 토큰은 kubectl이 aws eks get-token으로 인스턴스 역할에서 받음)
#   /etc/profile.d/iac-kubeconfig.sh가 KUBECONFIG를 지정 → ec2-user, ssm-user 등 모든 사용자가 바로 kubectl
#   클러스터 주소가 바뀌면 다시 실행됨 (파라미터에 클러스터 ARN·주소)
############################################################
locals {
  eksadm_instance_id = try(local.c.eksadm.instance_id, null)
  kubeconfig_on      = var.kubeconfig && local.eksadm_instance_id != null
}

module "kubeconfig" {
  source = "../../../aws-iac-terraform-module/module/management/aws-ssm-association-workload"

  associations = local.kubeconfig_on ? {
    "${local.np}-ssa-eksadmkube-01" = {
      instance_ids = [local.eksadm_instance_id]
      parameters = {
        commands = templatefile("${path.module}/src/kubeconfig.sh.tftpl", {
          cluster_name = var.cluster.name
          cluster_arn  = var.cluster.arn
          endpoint     = var.cluster.endpoint
          region       = data.aws_region.current.region
        })
      }
    }
  } : {}
}
