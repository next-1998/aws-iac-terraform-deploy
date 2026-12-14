############################################################
# Kyverno (06-eks-pod kyverno). 규칙 강제 엔진 + 기본 정책 3개 (README 3장 "Kyverno")
#   설치: helm kyverno (namespace kyverno, CRD 포함, 컨트롤러 4종 mgmt 배치)
#       → helm iac-policies (이 폴더 charts/iac-policies, ValidatingPolicy policies.kyverno.io/v1)
#     정책을 kubernetes_manifest로 만들지 않는 이유: CRD가 plan 때 없으면 plan이 실패
#     순서: LB Controller → kyverno (depends_on) → iac-policies (kyverno 릴리스의 namespace 값 참조)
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

  name             = "kyverno"
  namespace        = "kyverno"
  create_namespace = true
  repository       = var.kyverno.chart.repository
  chart            = var.kyverno.chart.name
  version          = var.kyverno.chart.version
  wait             = true
  atomic           = true # 실패하면 되돌림 (설치 실패 릴리스가 남아 다음 apply가 "cannot re-use a name"으로 막히지 않게)
  timeout          = 900

  values = [yamlencode({
    # 모든 이미지(컨트롤러·훅)를 <레지스트리>/ghcr/kyverno/<이미지>:<앱 버전>으로 받음
    # global 배치: 훅 Job(legacyPolicyCheck, CRD migration, scale-to-zero 등)이 따로 값을 안 받으면 이것을 씀
    #   (없으면 모든 노드에 taint가 있을 때 설치 전 훅이 뜨지 못해 실패, 2026-12-14 실계정 확인)
    global = {
      image        = { registry = var.kyverno.image_registry }
      nodeSelector = var.placement.node_selector
      tolerations  = var.placement.tolerations
    }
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

  depends_on = [helm_release.lbc] # LB Controller 다음 (main.tf LB Controller 설명)
}

# 기본 정책 (repo 차트). 켠 정책이 없으면 만들지 않음
resource "helm_release" "kyverno_policies" {
  count = local.kv_on && length(var.kyverno.policies) > 0 ? 1 : 0

  name      = "iac-policies"
  namespace = helm_release.kyverno[0].namespace # kyverno(CRD) 다음
  chart     = "${path.module}/charts/iac-policies"
  wait      = true
  atomic    = true # 실패하면 되돌림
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
