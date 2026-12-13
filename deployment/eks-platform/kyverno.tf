############################################################
# Kyverno (06-eks-pod kyverno). 규칙 강제 엔진 + 기본 정책 3개 (README 3장 "Kyverno")
#   설치: helm kyverno (namespace kyverno, CRD 포함, 컨트롤러 4종 mgmt 배치)
#       → helm iac-policies (이 폴더 charts/iac-policies, ValidatingPolicy policies.kyverno.io/v1)
#     정책을 kubernetes_manifest로 만들지 않는 이유: CRD가 plan 때 없으면 plan이 실패
#     순서는 kyverno 릴리스의 namespace 값을 넘겨 받는 것으로 정함 (depends_on 없음)
#   Kyverno 1.20부터 ClusterPolicy(kyverno.io)는 실행되지 않음 → 새 형식만 씀
############################################################

locals {
  kv_on = var.kyverno != null

  kv_placement = {
    nodeSelector      = var.placement.node_selector
    tolerations       = var.placement.tolerations
    priorityClassName = coalesce(var.platform_priority_class, "system-cluster-critical")
  }
}

resource "helm_release" "kyverno" {
  count = local.kv_on ? 1 : 0

  name                = "kyverno"
  namespace           = "kyverno"
  create_namespace    = true
  repository          = var.kyverno.chart.repository
  chart               = var.kyverno.chart.name
  version             = var.kyverno.chart.version
  repository_username = var.kyverno.chart.repository == null ? null : try(var.chart_auth.username, null)
  repository_password = var.kyverno.chart.repository == null ? null : try(var.chart_auth.password, null)
  wait                = true
  timeout             = 900

  values = [yamlencode({
    # 모든 이미지(컨트롤러·훅)를 <레지스트리>/ghcr/kyverno/<이미지>:<앱 버전>으로 받음
    global = { image = { registry = var.kyverno.image_registry } }
    admissionController = merge(local.kv_placement, {
      replicas = var.kyverno.replicas.admission
    })
    backgroundController = merge(local.kv_placement, {
      replicas = var.kyverno.replicas.background
    })
    cleanupController = merge(local.kv_placement, {
      replicas = var.kyverno.replicas.cleanup
    })
    reportsController = merge(local.kv_placement, {
      replicas = var.kyverno.replicas.reports
    })
    # 지울 때 webhook 정리 훅도 mgmt 노드에서 (이미지 readiness-checker, 태그 = 앱 버전)
    webhooksCleanup = {
      enabled      = true
      nodeSelector = var.placement.node_selector
      tolerations  = var.placement.tolerations
    }
  })]
}

# 기본 정책 (repo 차트). 켠 정책이 없으면 만들지 않음
resource "helm_release" "kyverno_policies" {
  count = local.kv_on && length(var.kyverno.policies) > 0 ? 1 : 0

  name      = "iac-policies"
  namespace = helm_release.kyverno[0].namespace # kyverno(CRD) 다음
  chart     = "${path.module}/charts/iac-policies"
  wait      = true
  timeout   = 300

  values = [yamlencode(local.kv_policy_values)]
}

locals {
  kv_policy_values = local.kv_on ? {
    # Audit: 리포트만 (webhook 실패 시 통과), Enforce: 거부 (webhook 실패 시 거부)
    validationActions = var.kyverno.action == "Enforce" ? ["Deny"] : ["Audit"]
    failurePolicy     = var.kyverno.action == "Enforce" ? "Fail" : "Ignore"
    excludeNamespaces = var.kyverno.exclude_namespaces
    policies          = { for p in ["restrict-registries", "disallow-latest-tag", "require-resources"] : p => contains(var.kyverno.policies, p) }
    allowedRegistries = var.kyverno.allowed_registries
  } : null
}
