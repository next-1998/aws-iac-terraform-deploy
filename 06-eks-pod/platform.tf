############################################################
# 06-eks-pod 기반 구성요소 (README 3·4장)
#   입력 검사 → 필요한 이미지·차트 목록 → (같은 계정 ECR이면) 있는지 확인 → deployment/eks-platform
#   오류가 하나라도 있으면 아무것도 만들지 않고 output platform이 이유를 보여 주며 막음
############################################################

locals {
  gp3_on = var.storage_classes.gp3.enabled
  efs_on = var.storage_classes.efs.enabled
  lbc_on = true # LB Controller는 필수 (06을 켜면 항상, 다른 릴리스는 그 다음에 설치)
  pc_on  = var.priority_classes.enabled
  ps_on  = var.pod_security.enabled
  ca_on  = var.node_autoscaler == "cluster-autoscaler"
  kp_on  = var.node_autoscaler == "karpenter"
  is_on  = var.istio.enabled
  igw_on = local.is_on && var.istio.gateway.enabled
  kv_on  = var.kyverno.enabled
  kd_on  = var.keda.enabled
  any_on = local.gp3_on || local.efs_on || local.lbc_on || local.pc_on || local.ps_on || local.ca_on || local.kp_on || local.is_on || local.kv_on || local.kd_on
  # 이미지·차트를 쓰는 구성요소
  needs_images = local.lbc_on || local.ca_on || local.kp_on || local.is_on || local.kv_on || local.kd_on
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

# 폐쇄망 endpoint 확인 (Cluster Autoscaler: autoscaling, Karpenter: sqs·ssm, KEDA: 고른 AWS 지표)
data "aws_ssm_parameter" "network_endpoints" {
  count = local.enabled && (local.ca_on || local.kp_on || local.kd_aws_on) ? 1 : 0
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
  # KEDA AWS 지표 → endpoint (dynamodb는 gateway)
  kd_aws_on   = local.kd_on && length(var.keda.aws_scalers) > 0
  kd_ep_map   = { sqs = "sqs", cloudwatch = "monitoring", kinesis = "kinesis-streams" }
  gateway_eps = keys(try(jsondecode(data.aws_ssm_parameter.network_endpoints[0].insecure_value).gateway, {}))
  kd_missing_ep = local.kd_aws_on && local.closed_net ? concat(
    [for s in var.keda.aws_scalers : local.kd_ep_map[s] if contains(keys(local.kd_ep_map), s) && !contains(local.interface_eps, local.kd_ep_map[s])],
    contains(var.keda.aws_scalers, "dynamodb") && !contains(local.gateway_eps, "dynamodb") ? ["dynamodb (gateway)"] : [],
  ) : []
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
    local.is_on ? {
      istio_pilot = "docker-hub/istio/pilot:${var.istio.version}"
      istio_proxy = "docker-hub/istio/proxyv2:${var.istio.version}"
      istio_cni   = "docker-hub/istio/install-cni:${var.istio.version}"
    } : {},
    local.kd_on ? { for i in ["keda", "keda-metrics-apiserver", "keda-admission-webhooks"] : replace(i, "-", "_") => "ghcr/kedacore/${i}:${var.keda.image_tag}" } : {},
    local.kv_on ? { for i in local.kv_images : "kyverno_${replace(i, "-", "_")}" => "ghcr/kyverno/${i}:${var.kyverno.image_tag}" } : {},
  )
  # 구성요소 → 차트 { name, version }
  charts = merge(
    local.lbc_on ? { lbc = { name = "aws-load-balancer-controller", version = var.lb_controller.chart_version } } : {},
    local.ca_on ? { ca = { name = "cluster-autoscaler", version = var.cluster_autoscaler.chart_version } } : {},
    local.kp_on ? { karpenter = { name = "karpenter", version = var.karpenter.chart_version } } : {},
    local.is_on ? {
      istio_base = { name = "base", version = var.istio.version }
      istio_cni  = { name = "cni", version = var.istio.version }
      istiod     = { name = "istiod", version = var.istio.version }
    } : {},
    local.igw_on ? { istio_gateway = { name = "gateway", version = var.istio.version } } : {},
    local.kv_on ? { kyverno = { name = "kyverno", version = var.kyverno.chart_version } } : {},
    local.kd_on ? { keda = { name = "keda", version = var.keda.chart_version } } : {},
  )

  # 레지스트리에 있어야 하는 것 (oci 차트는 <레지스트리>/charts/<차트>:<버전>)
  required_refs = merge(
    { for k, p in local.images : "image:${k}" => p },
    var.chart_source == "oci" ? { for k, c in local.charts : "chart:${k}" => "charts/${c.name}:${c.version}" } : {},
  )
  local_charts         = var.chart_source == "local" ? { for k, c in local.charts : k => "${path.module}/charts/${c.name}-${c.version}.tgz" } : {}
  missing_local_charts = [for k, p in local.local_charts : p if !fileexists(p)]
}

# 같은 리전 ECR이면 있는지 확인 (같은 계정, 다른 계정 중앙 ECR 모두. 다른 리전·다른 레지스트리는 확인 못 함 → check 경고). 07-eks-app과 같은 코드
module "image_check" {
  source = "../deployment/ecr-image-check"
  count  = local.enabled && local.needs_images && local.registry != null ? 1 : 0

  registry = local.registry
  refs     = local.required_refs
}

locals {
  is_ecr       = try(module.image_check[0].is_ecr, false)
  checked      = try(module.image_check[0].checked, false)
  ecr_account  = try(module.image_check[0].account, null)
  ecr_prefix   = try(module.image_check[0].prefix, null)
  ref_repo     = try(module.image_check[0].repos, {})
  missing_refs = try(module.image_check[0].missing, [])
}

# ── 입력 오류 (하나라도 있으면 만들지 않음) ─────────────────
locals {
  platform_errors = local.enabled ? compact([
    local.needs_images && local.registry == null ? "image_registry가 없습니다: 이미지·차트를 둔 레지스트리(예: <계정>.dkr.ecr.<리전>.amazonaws.com/<접두어>)를 넣으세요." : "",
    length(local.kd_missing_ep) > 0 ? "KEDA aws_scalers용 VPC endpoint가 없습니다: ${join(", ", local.kd_missing_ep)}. 01-network interface_endpoints(gateway는 gateway_endpoints)에 추가하세요." : "",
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
    local.igw_on && local.closed_net && var.istio.gateway.scheme == "internet-facing" ? "폐쇄망 사이트는 istio.gateway.scheme = \"internet-facing\"을 쓸 수 없습니다." : "",
    local.igw_on && length(local.istio_nlb_name) > 32 ? "Istio NLB 이름(${local.istio_nlb_name})이 32자를 넘습니다." : "",
    local.is_on && local.ps_on && contains(var.pod_security.namespaces, "istio-system") ? "pod_security.namespaces에 istio-system은 넣지 않습니다 (istio-cni가 노드 권한으로 실행)." : "",
  ]) : []
  platform_on = local.access_ok && local.any_on && length(local.platform_errors) == 0
}

# ECR 인증 (oci 차트를 ECR에서 받을 때)
#   토큰은 helm provider registries로 넘김 (versions.tf). helm_release 속성(repository_password)에 넣으면
#   plan마다 새 토큰이라 모든 릴리스가 매번 업그레이드됨 (2026-12-14 실계정 확인, README 12장)
data "aws_ecr_authorization_token" "charts" {
  count       = local.platform_on && length(local.charts) > 0 && var.chart_source == "oci" ? 1 : 0
  registry_id = local.ecr_account
}

locals {
  chart_registries = [for t in data.aws_ecr_authorization_token.charts : {
    url      = replace(t.proxy_endpoint, "https://", "oci://")
    username = t.user_name
    password = t.password
  }]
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

  pod_roles = merge(
    local.lbc_on ? { lbc = { template = "lbc" } } : {},
    local.ca_on ? { ca = { template = "ca" } } : {},
    local.kp_on ? { karpenter = { template = "karpenter" } } : {},
    local.kd_aws_on ? { keda = { template = "keda" } } : {},
  )
  karpenter = local.karpenter_settings
  istio     = local.istio_settings
  kyverno   = local.kyverno_settings
  keda      = local.keda_settings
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

# 같은 리전 ECR(같은 계정·다른 계정 중앙 ECR)이 아니면 이미지가 있는지 확인하지 못함 (경고만)
check "images_not_verified" {
  assert {
    condition     = !(local.enabled && local.needs_images && local.registry != null && !local.checked)
    error_message = "image_registry가 같은 리전 ECR(같은 계정 또는 다른 계정 중앙 ECR)이 아니라 이미지·차트가 있는지 확인하지 않았습니다. 필요한 목록은 output images를 보세요."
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

# Istio 값 (eks-platform istio 입력). istiod는 mgmt, gateway는 svc 노드
locals {
  istio_nlb_name = "${try(local.network_base.name_prefix, "")}-nlb-istio-01"
  # 만들 때만 (오류가 있으면 레지스트리·차트 파일이 없을 수 있음)
  chart_refs = !local.platform_on ? {} : { for k, c in local.charts : k => var.chart_source == "oci" ? {
    repository = "oci://${local.registry}/charts"
    name       = c.name
    version    = c.version
    } : {
    repository = null
    name       = local.local_charts[k]
    version    = null
  } }

  istio_settings = local.platform_on && local.is_on ? {
    charts = merge(
      { base = local.chart_refs.istio_base, cni = local.chart_refs.istio_cni, istiod = local.chart_refs.istiod },
      local.igw_on ? { gateway = local.chart_refs.istio_gateway } : {},
    )
    hub             = "${local.registry}/docker-hub/istio"
    tag             = var.istio.version
    istiod_replicas = var.istio.istiod_replicas
    ingress_class   = var.istio.ingress_class
    strict_mtls     = var.istio.strict_mtls
    inject_apps     = var.istio.inject_app_namespaces
    gateway = local.igw_on ? {
      scheme       = var.istio.gateway.scheme
      replicas     = var.istio.gateway.replicas
      max_replicas = var.istio.gateway.max_replicas
      autoscaling  = contains(local.addons, "metrics-server") # HPA는 metrics-server가 있을 때만, 없으면 replicas 고정
      placement    = module.eks_access[0].placement.svc
    } : null
  } : null
}

# Kyverno 값 (eks-platform kyverno 입력). 컨트롤러는 mgmt
# Kyverno 앱 레지스트리(이 계정 ECR)용
data "aws_caller_identity" "kv" {
  count = local.platform_on && local.kv_on ? 1 : 0
}

locals {
  # 차트가 쓰는 이미지 (태그 = 차트 appVersion). 훅: kyverno-cli(CRD 이전·옛 정책 확인), readiness-checker(지울 때 webhook 정리)
  kv_images = ["kyverno", "kyvernopre", "background-controller", "cleanup-controller", "reports-controller", "kyverno-cli", "readiness-checker"]
  # 앱 이미지 레지스트리: 07 image_registry 기본값(이 계정 ECR + app_repository_prefix 기본 svc)과 같음.
  # 앱은 각 계정에 둠 (사용자 결정 2026-12-17) → CI/CD 구성이라 image_registry가 DevOps 중앙 ECR이어도 앱은 허용.
  # 07 접두어를 바꾼 사이트는 allowed_registries에 추가
  kv_app_registry = try("${data.aws_caller_identity.kv[0].account_id}.dkr.ecr.${data.aws_region.current.region}.amazonaws.com/svc", null)

  # 정책을 적용하지 않는 namespace (시스템·06 구성요소·05 addon). 사이트 exclude_namespaces를 더함
  kv_system_namespaces = [
    "kube-system", "kube-public", "kube-node-lease", "kyverno", "istio-system",
    "amazon-cloudwatch", "amazon-network-flow-monitor", "amazon-guardduty", "cert-manager", "external-dns", "opentelemetry-operator-system",
  ]

  kyverno_settings = local.platform_on && local.kv_on ? {
    chart          = local.chart_refs.kyverno
    image_registry = "${local.registry}/ghcr"
    replicas       = var.kyverno.replicas
    action         = var.kyverno.action
    policies       = sort(distinct(var.kyverno.policies))
    # restrict-registries: image_registry(관리용) + 이 계정 ECR svc/(앱, 07 기본 레지스트리와 같음) + 추가 허용
    allowed_registries = distinct(concat([local.registry, local.kv_app_registry], var.kyverno.allowed_registries))
    exclude_namespaces = sort(distinct(concat(local.kv_system_namespaces, var.kyverno.exclude_namespaces)))
  } : null
}

# KEDA 값 (eks-platform keda 입력). mgmt 배치, AWS 지표를 고르면 operator Pod Identity 역할
locals {
  keda_settings = local.platform_on && local.kd_on ? {
    chart          = local.chart_refs.keda
    image_registry = "${local.registry}/ghcr"
    replicas       = var.keda.replicas
    aws_scalers    = sort(distinct(var.keda.aws_scalers))
  } : null
}
