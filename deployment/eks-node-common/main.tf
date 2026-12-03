############################################################
# 05-eks-node 공통: 노드그룹 서브넷 결정 + Pod·노드 로그 그룹
#   노드그룹 서브넷 (노드그룹마다)
#     1) 태그 Use-eks-<노드그룹> = true + Tier = private 서브넷이 AZ마다 있으면 → 그 서브넷 (routable 배치)
#     2) 없으면 → 04-eks가 만든 내부 대역 EKS 칸 서브넷 (계약 slot_subnet_ids. 같은 칸 노드그룹은 같이 씀)
#     3) 둘 다 없으면 → 05-eks-node가 plan에서 막음
#   로그 그룹 (Terraform이 미리 만듦: CMK, 보관 기간. 수집기에는 로그 그룹 생성 권한을 주지 않음)
#     Container Insights /aws/containerinsights/<클러스터>/performance (AWS 고정 이름, amazon-cloudwatch-observability 지표)
#     Pod 로그         /<VPC>/eks/<클러스터>/pod/<namespace> (log_namespaces마다, fluent-bit), /pod/_others (목록에 없는 namespace)
#     노드 로그        /<VPC>/eks/<클러스터>/node (kubelet, containerd)
#     컨트롤 플레인 로그는 04-eks. S3로 보내는 것은 00-bootstrap 계정 구독
############################################################
locals {
  base          = var.network.base
  site          = local.base.site
  np            = local.base.name_prefix
  resource_tags = local.base.resource_tags
  azs           = local.base.azs
  cluster_name  = var.cluster.cluster_name

  ng_tagged = { for ng, s in var.node_groups : ng => module.subnet_use[ng].mode == "tagged" }

  # 노드그룹 → AZ → 서브넷 ID·CIDR·쓸 수 있는 IP 수
  ng_subnet_ids   = { for ng, s in var.node_groups : ng => local.ng_tagged[ng] ? module.subnet_use[ng].subnet_ids : try(var.cluster.slot_subnet_ids[s], {}) }
  ng_subnet_cidrs = { for ng, s in var.node_groups : ng => local.ng_tagged[ng] ? module.subnet_use[ng].subnet_cidrs : try(var.cluster.slot_subnet_cidrs[s], {}) }
  usable_ips      = { for p in range(16, 29) : tostring(p) => pow(2, 32 - p) - 5 } # AWS가 서브넷마다 5개 예약
  ng_usable_ips   = { for ng, cs in local.ng_subnet_cidrs : ng => { for az, c in cs : az => lookup(local.usable_ips, split("/", c)[1], 0) if c != null } }
  ng_missing_azs  = { for ng, ids in local.ng_subnet_ids : ng => [for az in local.azs : az if !contains(keys(ids), az)] }
  mgmt_node_group = try(sort([for ng, s in var.node_groups : ng if s == "mgmt"])[0], null)
  log_prefix      = "/${local.base.vpc_name}/eks/${local.cluster_name}"
  log_groups = merge(
    var.container_insights ? { performance = "/aws/containerinsights/${local.cluster_name}/performance" } : {},
    var.pod_logs ? merge(
      { for ns in var.log_namespaces : "pod_${ns}" => "${local.log_prefix}/pod/${ns}" },
      { pod__others = "${local.log_prefix}/pod/_others", node = "${local.log_prefix}/node" },
    ) : {},
  )
}

module "subnet_use" {
  source   = "../../../aws-iac-terraform-module/module/_subnet_use_lookup"
  for_each = var.node_groups

  label           = "EKS 노드그룹 ${each.key} 서브넷"
  vpc_id          = local.base.vpc_id
  azs             = local.azs
  use             = "eks-${each.key}"
  tier            = "private"
  own_name_prefix = "${local.np}-sbn-eks${each.value}-"
  need_cidrs      = true
}

module "log_group" {
  source   = "../../../aws-iac-terraform-module/module/monitor_log/aws-cloudwatch-workload/loggroup"
  for_each = local.log_groups

  name              = each.value
  retention_in_days = var.log_retention_days
  kms_key_id        = var.logs_kms_key_arn

  common_tags   = var.common_tags
  resource_tags = local.resource_tags
  site          = local.site
  stack         = var.name
  key_target    = "eks${var.cluster.cluster_key}_${replace(each.key, "-", "_")}"
}
