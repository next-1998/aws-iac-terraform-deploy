############################################################
# 06-eks-pod 기반 구성요소 (README 3·4장)
#   입력 검사 → 필요한 이미지·차트 목록 → (같은 계정 ECR이면) 있는지 확인 → deployment/eks-platform
#   오류가 하나라도 있으면 아무것도 만들지 않고 output platform이 이유를 보여 주며 막음
############################################################

locals {
  gp3_on = var.storage_classes.gp3.enabled
  efs_on = var.storage_classes.efs.enabled
  lbc_on = var.lb_controller.enabled
  pc_on  = var.priority_classes.enabled
  ps_on  = var.pod_security.enabled
  ca_on  = var.node_autoscaler == "cluster-autoscaler"
  kp_on  = var.node_autoscaler == "karpenter"
  any_on = local.gp3_on || local.efs_on || local.lbc_on || local.pc_on || local.ps_on || local.ca_on || local.kp_on
  # 이미지·차트를 쓰는 구성요소
  needs_images = local.lbc_on || local.ca_on || local.kp_on
}

# ── 앞 단계 계약 (켠 구성요소가 쓰는 것만) ──────────────────
data "aws_ssm_parameter" "network_base" {
  count = local.enabled && local.any_on ? 1 : 0
  name  = "/iac/${var.site}/01-network/base"
}

data "aws_ssm_parameter" "bootstrap_kms" {
  count = local.enabled && (local.gp3_on || local.kp_on) ? 1 : 0
  name  = "/iac/_account/00-bootstrap/kms"
}

# 폐쇄망 endpoint 확인 (Cluster Autoscaler: autoscaling, Karpenter: sqs·ssm)
data "aws_ssm_parameter" "network_endpoints" {
  count = local.enabled && (local.ca_on || local.kp_on) ? 1 : 0
  name  = "/iac/${var.site}/01-network/endpoints"
}

data "aws_ssm_parameter" "efs" {
  count = local.enabled && local.efs_on ? 1 : 0
  name  = "/iac/${var.site}/02-efs/efs"
}

locals {
  network_base  = try(jsondecode(data.aws_ssm_parameter.network_base[0].insecure_value), {})
  nodes         = try(jsondecode(data.aws_ssm_parameter.nodes[0].insecure_value), {})
  addons        = keys(try(local.nodes.addons, {}))
  ebs_kms_key   = try(jsondecode(data.aws_ssm_parameter.bootstrap_kms[0].insecure_value).key_arns.ebs, null)
  efs_all       = try(jsondecode(data.aws_ssm_parameter.efs[0].insecure_value), {})
  efs_key       = var.storage_classes.efs.file_system != null ? var.storage_classes.efs.file_system : try(one(keys(local.efs_all)), null)
  efs_id        = try(local.efs_all[local.efs_key].id, null)
  interface_eps = try(jsondecode(data.aws_ssm_parameter.network_endpoints[0].insecure_value).interface, [])
  closed_net    = !try(local.network_base.enable_public, false)
  ca_missing_ep = local.ca_on && local.closed_net ? [for e in ["autoscaling"] : e if !contains(local.interface_eps, e)] : []
  # Cluster Autoscaler는 클러스터와 minor 버전이 같아야 함 (v1.37.x ↔ 1.37)
  cluster_minor = try(regex("^([0-9]+[.][0-9]+)", module.eks_access[0].cluster.version)[0], null)
  ca_minor      = try(regex("^v([0-9]+[.][0-9]+)", var.cluster_autoscaler.image_tag)[0], null)
  kp_missing_ep = local.kp_on && local.closed_net ? [for e in ["sqs", "ssm"] : e if !contains(local.interface_eps, e)] : []
}

# ── Karpenter 노드 값 (04-eks 칸 서브넷, 같은 칸 05 노드그룹의 SG·AMI) ──
locals {
  cluster_c  = try(jsondecode(data.aws_ssm_parameter.cluster[0].insecure_value), {})
  kp_subnets = local.kp_on ? sort(values(try(local.cluster_c.slot_subnet_ids[var.karpenter.slot], {}))) : []
  # 같은 칸 05 노드그룹 (있으면 SG·AMI·아키텍처를 따름. Karpenter 노드가 같은 칸 managed 노드와 같은 규칙을 받음)
  kp_slot_ngs = local.kp_on ? { for k, g in try(local.nodes.node_groups, {}) : k => g if try(g.slot, null) == var.karpenter.slot } : {}
  kp_ng_sgs   = sort(distinct(compact([for k, g in local.kp_slot_ngs : try(g.sg_id, "")])))
  kp_ng_amis  = distinct([for k, g in local.kp_slot_ngs : g.ami if can(regex("^ami-", try(g.ami, "")))])
  kp_ng_dates = distinct(compact([for k, g in local.kp_slot_ngs : try(regex("-([0-9]{8})$", g.release_version)[0], "") if !can(regex("^ami-", try(g.ami, "")))]))
  kp_ami_id   = var.karpenter.ami_id != null ? var.karpenter.ami_id : var.karpenter.ami_alias == null && length(local.kp_ng_amis) == 1 ? local.kp_ng_amis[0] : null
  kp_ami_alias = local.kp_ami_id != null ? null : var.karpenter.ami_alias != null ? var.karpenter.ami_alias : (
    length(local.kp_ng_dates) == 1 ? "al2023@v${local.kp_ng_dates[0]}" : null
  )
  kp_arm = anytrue([for k, g in local.kp_slot_ngs : strcontains(try(g.ami, ""), "ARM")])
  kp_requirements = var.karpenter.requirements != null ? var.karpenter.requirements : [
    { key = "kubernetes.io/os", operator = "In", values = ["linux"] },
    { key = "kubernetes.io/arch", operator = "In", values = [local.kp_arm ? "arm64" : "amd64"] },
    { key = "karpenter.sh/capacity-type", operator = "In", values = ["on-demand"] },
    { key = "karpenter.k8s.aws/instance-category", operator = "In", values = ["c", "m", "r"] },
    { key = "karpenter.k8s.aws/instance-generation", operator = "Gt", values = ["4"] },
  ]
  kp_label_key = try(module.eks_access[0].placement.label_key, "iac/role")
}

# ── 이미지·차트 목록 (경로 규칙 고정: README 4장) ──────────
locals {
  registry = var.image_registry == null ? null : trimsuffix(var.image_registry, "/")

  # 구성요소 → 이미지 (레지스트리 아래 경로:태그)
  images = merge(
    local.lbc_on ? { lbc = "ecr-public/eks/aws-load-balancer-controller:${var.lb_controller.image_tag}" } : {},
    local.ca_on ? { ca = "k8s/autoscaling/cluster-autoscaler:${var.cluster_autoscaler.image_tag}" } : {},
    local.kp_on ? { karpenter = "ecr-public/karpenter/controller:${var.karpenter.image_tag}" } : {},
  )
  # 구성요소 → 차트 { name, version }
  charts = merge(
    local.lbc_on ? { lbc = { name = "aws-load-balancer-controller", version = var.lb_controller.chart_version } } : {},
    local.ca_on ? { ca = { name = "cluster-autoscaler", version = var.cluster_autoscaler.chart_version } } : {},
    local.kp_on ? { karpenter = { name = "karpenter", version = var.karpenter.chart_version } } : {},
  )

  # 레지스트리에 있어야 하는 것 (oci 차트는 <레지스트리>/charts/<차트>:<버전>)
  required_refs = merge(
    { for k, p in local.images : "image:${k}" => p },
    var.chart_source == "oci" ? { for k, c in local.charts : "chart:${k}" => "charts/${c.name}:${c.version}" } : {},
  )
  local_charts         = var.chart_source == "local" ? { for k, c in local.charts : k => "${path.module}/charts/${c.name}-${c.version}.tgz" } : {}
  missing_local_charts = [for k, p in local.local_charts : p if !fileexists(p)]

  # 같은 계정·리전 ECR이면 있는지 확인 (다른 계정 ECR·다른 레지스트리는 확인 못 함 → check 경고)
  ecr_match   = local.registry == null ? null : regex("^(?:([0-9]{12})\\.dkr\\.ecr\\.([a-z0-9-]+)\\.amazonaws\\.com(?:/(.*))?)?", local.registry)
  ecr_account = try(local.ecr_match[0], null)
  ecr_region  = try(local.ecr_match[1], null)
  ecr_prefix  = try(local.ecr_match[2], null)
  is_ecr      = local.ecr_account != null
  same_ecr    = local.is_ecr && local.ecr_account == try(data.aws_caller_identity.current[0].account_id, "") && local.ecr_region == data.aws_region.current.region
  check_ecr   = local.enabled && local.needs_images && local.same_ecr

  # 저장소 이름 → 필요한 태그
  ref_repo = { for k, p in local.required_refs : k => {
    repo = join("/", compact([local.ecr_prefix, split(":", p)[0]]))
    tag  = split(":", p)[1]
  } }
}

data "aws_caller_identity" "current" {
  count = local.enabled && local.needs_images && local.registry != null ? 1 : 0
}

data "aws_ecr_repositories" "this" {
  count = local.check_ecr ? 1 : 0
}

locals {
  existing_repos = toset(try(data.aws_ecr_repositories.this[0].names, []))
  repos_to_read  = local.check_ecr ? toset([for k, r in local.ref_repo : r.repo if contains(local.existing_repos, r.repo)]) : toset([])
}

data "aws_ecr_images" "this" {
  for_each        = local.repos_to_read
  repository_name = each.key
}

locals {
  repo_tags = { for r, d in data.aws_ecr_images.this : r => toset(compact([for i in d.image_ids : try(i.image_tag, "")])) }
  missing_refs = local.check_ecr ? sort([
    for k, r in local.ref_repo : "${r.repo}:${r.tag}" if !contains(try(local.repo_tags[r.repo], toset([])), r.tag)
  ]) : []
}

# ── 입력 오류 (하나라도 있으면 만들지 않음) ─────────────────
locals {
  platform_errors = local.enabled ? compact([
    local.needs_images && local.registry == null ? "image_registry가 없습니다: 이미지·차트를 둔 레지스트리(예: <계정>.dkr.ecr.<리전>.amazonaws.com/<접두어>)를 넣으세요." : "",
    length(local.kp_missing_ep) > 0 ? "Karpenter용 VPC endpoint가 없습니다: ${join(", ", local.kp_missing_ep)}. 01-network interface_endpoints에 추가하세요." : "",
    local.kp_on && length(local.kp_subnets) == 0 ? "karpenter.slot(${var.karpenter.slot}): 04-eks 계약에 그 칸 서브넷이 없습니다 (04-eks EKS 서브넷 칸 확인)." : "",
    local.kp_on && local.kp_ami_id == null && local.kp_ami_alias == null ? "karpenter: AMI를 정하지 못했습니다. 같은 칸(${var.karpenter.slot}) 05 노드그룹이 없거나 AMI가 여러 개입니다 → karpenter.ami_id 또는 ami_alias(al2023@v<날짜>)를 넣으세요." : "",
    local.kp_on && local.ebs_kms_key == null ? "karpenter: 00-bootstrap kms 계약에 ebs 키가 없습니다 (노드 루트 디스크 암호화)." : "",
    local.kp_on && !try(module.eks_access[0].placement.separated, false) ? "karpenter: 관리 노드(mgmt)가 따로 없습니다. Karpenter는 svc 노드만 맡으므로 05-eks-node에 mgmt 노드그룹(컨트롤러 실행 위치)을 두세요." : "",
    length(local.ca_missing_ep) > 0 ? "Cluster Autoscaler용 VPC endpoint가 없습니다: ${join(", ", local.ca_missing_ep)}. 01-network interface_endpoints에 추가하세요." : "",
    local.ca_on && local.cluster_minor != null && local.ca_minor != local.cluster_minor ? "cluster_autoscaler.image_tag(${var.cluster_autoscaler.image_tag})는 클러스터 버전(${local.cluster_minor})과 minor가 같아야 합니다 (예: v${coalesce(local.cluster_minor, "1.x")}.0). chart_version도 그 버전용으로 맞추세요." : "",
    local.needs_images && var.chart_source == "oci" && !local.is_ecr && local.registry != null ? "chart_source = \"oci\"는 ECR 레지스트리만 지원합니다 (인증 토큰). 다른 레지스트리면 chart_source = \"local\"로 차트 .tgz를 charts/에 두세요." : "",
    length(local.missing_local_charts) > 0 ? "차트 파일이 없습니다: ${join(", ", local.missing_local_charts)} (chart_source = \"local\")." : "",
    length(local.missing_refs) > 0 ? "레지스트리에 없는 이미지·차트: ${join(", ", local.missing_refs)}. 반입한 뒤 다시 plan하세요 (README 4장)." : "",
    local.gp3_on && !contains(local.addons, "aws-ebs-csi-driver") ? "storage_classes.gp3: 05-eks-node에 aws-ebs-csi-driver addon이 없습니다." : "",
    local.gp3_on && local.ebs_kms_key == null ? "storage_classes.gp3: 00-bootstrap kms 계약에 ebs 키가 없습니다." : "",
    local.efs_on && !contains(local.addons, "aws-efs-csi-driver") ? "storage_classes.efs: 05-eks-node에 aws-efs-csi-driver addon이 없습니다." : "",
    local.efs_on && local.efs_id == null ? "storage_classes.efs: 02-efs 파일 시스템을 찾지 못했습니다 (file_system = 02-efs 키${length(local.efs_all) > 1 ? ", 여러 개라 꼭 지정: ${join(", ", sort(keys(local.efs_all)))}" : ""})." : "",
    local.any_on && try(local.network_base.vpc_id, null) == null ? "01-network base 계약에 vpc_id가 없습니다." : "",
  ]) : []
  platform_on = local.access_ok && local.any_on && length(local.platform_errors) == 0
}

# ECR 인증 (oci 차트를 ECR에서 받을 때)
data "aws_ecr_authorization_token" "charts" {
  count       = local.platform_on && length(local.charts) > 0 && var.chart_source == "oci" ? 1 : 0
  registry_id = local.ecr_account
}

module "platform" {
  source = "../deployment/eks-platform"
  count  = local.platform_on ? 1 : 0

  np          = local.network_base.name_prefix
  site        = var.site
  common_tags = var.common_tags

  cluster = {
    name     = module.eks_access[0].cluster.name
    region   = data.aws_region.current.region
    vpc_id   = local.network_base.vpc_id
    endpoint = local.cluster_c.endpoint
  }
  placement = module.eks_access[0].placement.mgmt

  storage = {
    gp3 = local.gp3_on ? {
      name        = var.storage_classes.gp3.name
      default     = var.storage_classes.gp3.default
      kms_key_arn = local.ebs_kms_key
      iops        = var.storage_classes.gp3.iops
      throughput  = var.storage_classes.gp3.throughput
    } : null
    efs = local.efs_on ? {
      name            = var.storage_classes.efs.name
      file_system_id  = local.efs_id
      directory_perms = var.storage_classes.efs.directory_perms
    } : null
  }

  priority_classes        = local.pc_on ? var.priority_classes.classes : {}
  platform_priority_class = local.pc_on && contains(keys(var.priority_classes.classes), "iac-platform") ? "iac-platform" : null
  pod_security = local.ps_on ? {
    enforce    = var.pod_security.enforce
    warn       = var.pod_security.warn
    namespaces = var.pod_security.namespaces
  } : null

  chart_auth = length(data.aws_ecr_authorization_token.charts) > 0 ? {
    username = data.aws_ecr_authorization_token.charts[0].user_name
    password = data.aws_ecr_authorization_token.charts[0].password
  } : null

  pod_roles = merge(
    local.lbc_on ? { lbc = { template = "lbc" } } : {},
    local.ca_on ? { ca = { template = "ca" } } : {},
    local.kp_on ? { karpenter = { template = "karpenter" } } : {},
  )
  karpenter = local.karpenter_settings
  cluster_autoscaler = local.ca_on ? {
    chart = var.chart_source == "oci" ? {
      repository = "oci://${local.registry}/charts"
      name       = local.charts.ca.name
      version    = local.charts.ca.version
      } : {
      repository = null
      name       = local.local_charts.ca
      version    = null
    }
    image     = "${local.registry}/${split(":", local.images.ca)[0]}"
    image_tag = var.cluster_autoscaler.image_tag
    replicas  = var.cluster_autoscaler.replicas
  } : null

  lb_controller = local.lbc_on ? {
    chart = var.chart_source == "oci" ? {
      repository = "oci://${local.registry}/charts"
      name       = local.charts.lbc.name
      version    = local.charts.lbc.version
      } : {
      repository = null
      name       = local.local_charts.lbc
      version    = null
    }
    image                 = "${local.registry}/${split(":", local.images.lbc)[0]}"
    image_tag             = var.lb_controller.image_tag
    replicas              = var.lb_controller.replicas
    ingress_class         = var.lb_controller.ingress_class
    default_ingress_class = var.lb_controller.default_ingress_class
  } : null
}

# 같은 계정 ECR이 아니면 이미지가 있는지 확인하지 못함 (경고만)
check "images_not_verified" {
  assert {
    condition     = !(local.enabled && local.needs_images && local.registry != null && !local.same_ecr)
    error_message = "image_registry가 같은 계정·리전 ECR이 아니라 이미지·차트가 있는지 확인하지 않았습니다. 필요한 목록은 output images를 보세요."
  }
}

# ── 계약 /iac/<site>/06-eks-pod/platform (07-eks-app이 읽음) ──
module "contract" {
  source = "../../aws-iac-terraform-module/module/management/aws-ssm-parameter-workload"
  count  = local.platform_on ? 1 : 0

  path_prefix = "/iac/${var.site}/06-eks-pod"
  description = "06-eks-pod 묶음 (StorageClass, IngressClass, 켠 구성요소, 배치 값)"
  parameters = {
    platform = merge(module.platform[0].platform, {
      image_registry = local.registry
      placement      = module.eks_access[0].placement
    })
  }

  common_tags = var.common_tags
  site        = var.site
  stack       = "06-eks-pod"
  key_target  = "contract"
}

# Karpenter 값 (eks-platform karpenter 입력)
locals {
  karpenter_settings = local.kp_on ? {
    chart = var.chart_source == "oci" ? {
      repository = "oci://${local.registry}/charts"
      name       = local.charts.karpenter.name
      version    = local.charts.karpenter.version
      } : {
      repository = null
      name       = local.local_charts.karpenter
      version    = null
    }
    image              = "${local.registry}/${split(":", local.images.karpenter)[0]}"
    image_tag          = var.karpenter.image_tag
    replicas           = var.karpenter.replicas
    isolated_vpc       = local.closed_net
    subnet_ids         = local.kp_subnets
    security_group_ids = compact(concat([try(local.cluster_c.cluster_security_group_id, "")], local.kp_ng_sgs))
    ami                = { id = local.kp_ami_id, alias = local.kp_ami_alias }
    kms_key_arn        = local.ebs_kms_key
    disk_size          = var.karpenter.disk_size
    metadata_hop_limit = var.karpenter.metadata_hop_limit
    node_tags          = merge(var.common_tags, var.karpenter.node_tags)
    # 서비스용 Pod가 nodeSelector(iac/role = svc)로 고르는 라벨 (05 svc 노드그룹과 같음, 코드 값 우선)
    labels               = merge(var.karpenter.labels, { (local.kp_label_key) = "svc" })
    taints               = var.karpenter.taints
    requirements         = local.kp_requirements
    limits               = var.karpenter.limits
    expire_after         = var.karpenter.expire_after
    consolidation_policy = var.karpenter.consolidation_policy
    consolidate_after    = var.karpenter.consolidate_after
  } : null
}
