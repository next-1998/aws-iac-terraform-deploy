############################################################
# 07-eks-app 앱 (README 3장). 보조 배포: 이미 만들어진 이미지를 바로 올림 (앱 배포의 기본은 CI/CD)
#   06-eks-pod 계약(IngressClass, Pod Security, Istio) + 레지스트리(기본 이 계정 ECR svc/) → 입력 검사 → (같은 계정 ECR이면) 이미지 확인 → deployment/eks-app
#   오류가 하나라도 있으면 아무것도 만들지 않고 output apps가 이유를 보여 주며 막음
############################################################

locals {
  apps_on    = local.enabled && length(var.apps) > 0
  ingress_on = anytrue([for k, a in var.apps : a.ingress != null])
}

# 06-eks-pod 계약: 06에서 구성요소를 하나도 켜지 않았으면 없음 → 경로로 읽어 없으면 빈 값 (오류 아님)
data "aws_ssm_parameters_by_path" "eks_pod" {
  count = local.apps_on ? 1 : 0
  path  = "/iac/${var.site}/06-eks-pod"
}

# 기본 레지스트리(이 계정 ECR)용
data "aws_caller_identity" "current" {
  count = local.apps_on && var.image_registry == null ? 1 : 0
}

# 폐쇄망인지 (internet-facing Ingress 거부)
data "aws_ssm_parameter" "network_base" {
  count = local.apps_on && local.ingress_on ? 1 : 0
  name  = "/iac/${var.site}/01-network/base"
}

locals {
  # 계약은 비밀값이 아닌 String (by_path values는 provider가 민감 값으로 표시 → count에 쓰도록 풂)
  eks_pod_values = try(nonsensitive(data.aws_ssm_parameters_by_path.eks_pod[0].values), data.aws_ssm_parameters_by_path.eks_pod[0].values, [])
  eks_pod_params = try(zipmap(data.aws_ssm_parameters_by_path.eks_pod[0].names, local.eks_pod_values), {})
  platform       = try(jsondecode(local.eks_pod_params["/iac/${var.site}/06-eks-pod/platform"]), {})
  closed_net     = !try(jsondecode(data.aws_ssm_parameter.network_base[0].insecure_value).enable_public, false)

  # 앱 이미지는 이 계정 ECR (06 관리용 레지스트리를 따라가지 않음: CI/CD 구성이면 06은 DevOps 중앙 ECR)
  registry      = var.image_registry != null ? trimsuffix(var.image_registry, "/") : try("${data.aws_caller_identity.current[0].account_id}.dkr.ecr.${data.aws_region.current.region}.amazonaws.com/${var.app_repository_prefix}", null)
  ingress_class = try(local.platform.ingress_class, null)
  pod_security  = try(local.platform.pod_security, null)
  # Istio를 고른 사이트: Ingress는 gateway가 받고(앞단 NLB scheme은 06이 정함), namespace에 sidecar 주입 라벨
  istio         = try(local.platform.istio, null)
  istio_ingress = try(local.istio.gateway, null) != null
  istio_scheme  = try(local.istio.gateway.scheme, null)
}

# ── 이미지 확인 (06-eks-pod와 같은 코드) ─────────────────────
module "image_check" {
  source = "../deployment/ecr-image-check"
  count  = local.apps_on && local.registry != null ? 1 : 0

  registry = local.registry
  refs     = { for k, a in var.apps : "app:${k}" => a.image }
}

locals {
  checked      = try(module.image_check[0].checked, false)
  missing_refs = try(module.image_check[0].missing, [])
}

# ── 입력 오류 (하나라도 있으면 만들지 않음) ─────────────────
locals {
  internet_apps = sort([for k, a in var.apps : k if try(a.ingress.scheme, "") == "internet-facing"])
  root_apps     = sort([for k, a in var.apps : k if a.run_as_root])
  # Istio gateway 앞단 NLB와 scheme이 다른 앱 (앱마다 다른 LB를 만들지 않음)
  scheme_mismatch = local.istio_ingress ? sort([for k, a in var.apps : k if a.ingress != null && try(a.ingress.scheme, "") != local.istio_scheme]) : []

  apps_errors = local.apps_on ? compact([
    local.ingress_on && local.ingress_class == null ? "ingress를 쓰는 앱이 있는데 06-eks-pod IngressClass가 없습니다: 06-eks-pod를 먼저 배포하세요 (eks_pod_enabled = true, LB Controller는 필수로 설치됨)." : "",
    local.closed_net && length(local.internet_apps) > 0 ? "폐쇄망 사이트는 internet-facing Ingress를 쓸 수 없습니다: ${join(", ", local.internet_apps)}." : "",
    try(local.pod_security.enforce, "") == "restricted" && length(local.root_apps) > 0 ? "06 Pod Security가 restricted라 root 실행(run_as_root)을 쓸 수 없습니다: ${join(", ", local.root_apps)}." : "",
    length(local.scheme_mismatch) > 0 ? "06 Istio gateway(앞단 NLB ${coalesce(local.istio_scheme, "-")})를 지나므로 ingress.scheme이 같아야 합니다: ${join(", ", local.scheme_mismatch)}." : "",
    length(local.missing_refs) > 0 ? "레지스트리에 없는 이미지: ${join(", ", local.missing_refs)}. 반입한 뒤 다시 plan하세요 (06-eks-pod README 4장)." : "",
  ]) : []
  apps_ok = local.access_ok && local.apps_on && length(local.apps_errors) == 0

  # namespace → 라벨 (06 Pod Security 값이 있으면 같은 라벨, 06 Istio 주입 라벨)
  app_namespaces = { for ns in distinct([for k, a in var.apps : a.namespace]) : ns => merge(local.pod_security == null ? {} : {
    "pod-security.kubernetes.io/enforce" = local.pod_security.enforce
    "pod-security.kubernetes.io/warn"    = local.pod_security.warn
    "pod-security.kubernetes.io/audit"   = local.pod_security.warn
  }, try(local.istio.inject_label, {})) }
}

module "apps" {
  source = "../deployment/eks-app"
  count  = local.apps_ok ? 1 : 0

  apps = { for k, a in var.apps : k => merge(a, {
    image = "${local.registry}/${a.image}"
  }) }
  namespaces    = local.app_namespaces
  placement     = module.eks_access[0].placement.svc
  ingress_class = local.ingress_on ? local.ingress_class : null
  ingress_alb   = !local.istio_ingress
}

# 같은 리전 ECR(같은 계정·다른 계정 중앙 ECR)이 아니면 이미지가 있는지 확인하지 못함 (경고만)
check "images_not_verified" {
  assert {
    condition     = !(local.apps_on && local.registry != null && !local.checked)
    error_message = "image_registry가 같은 리전 ECR(같은 계정 또는 다른 계정 중앙 ECR)이 아니라 앱 이미지가 있는지 확인하지 않았습니다. 이미지가 없으면 apply 때 Pod가 이미지를 받지 못해 실패합니다."
  }
}
