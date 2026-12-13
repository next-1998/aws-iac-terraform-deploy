############################################################
# KEDA (06-eks-pod keda). 이벤트 기반 Pod 확장 엔진 (README 3장 "KEDA")
#   설치: helm keda (namespace keda, CRD 포함, operator·metrics server·webhooks mgmt 배치)
#   AWS 지표(aws_scalers)를 고르면 keda-operator Pod Identity 역할 <np>-role-podkeda-01 (읽기만) + 연결
#     앱 TriggerAuthentication은 podIdentity provider aws (identityOwner keda = 이 역할)
#   ScaledObject·TriggerAuthentication은 앱과 함께 CI/CD가 올림 (06은 엔진·권한만)
############################################################

locals {
  keda_on     = var.keda != null
  keda_aws_on = local.keda_on && length(try(var.keda.aws_scalers, [])) > 0
  keda_sa     = "keda-operator"
}

module "keda_pod_identity" {
  source = "../../../aws-iac-terraform-module/module/container/aws-eks-workload/pod-identity-association"
  count  = local.keda_aws_on ? 1 : 0

  cluster_name    = var.cluster.name
  namespace       = "keda"
  service_account = local.keda_sa
  role_arn        = local.role_arns["keda"]

  common_tags = var.common_tags
  site        = var.site
  stack       = "eks-platform"
  key_target  = "keda"
}

resource "helm_release" "keda" {
  count = local.keda_on ? 1 : 0

  name                = "keda"
  namespace           = "keda"
  create_namespace    = true
  repository          = var.keda.chart.repository
  chart               = var.keda.chart.name
  version             = var.keda.chart.version
  repository_username = var.keda.chart.repository == null ? null : try(var.chart_auth.username, null)
  repository_password = var.keda.chart.repository == null ? null : try(var.chart_auth.password, null)
  wait                = true
  timeout             = 600

  values = [yamlencode({
    # 이미지 <레지스트리>/ghcr/kedacore/<이미지>:<앱 버전>
    global = { image = { registry = var.keda.image_registry } }
    # AWS 권한이 있으면 Pod Identity 연결 뒤에 설치 (연결 출력 값을 참조, depends_on 없음)
    clusterName       = local.keda_aws_on ? module.keda_pod_identity[0].cluster_name : var.cluster.name
    nodeSelector      = var.placement.node_selector
    tolerations       = var.placement.tolerations
    priorityClassName = coalesce(var.platform_priority_class, "system-cluster-critical")
    operator          = { replicaCount = var.keda.replicas.operator }
    metricsServer     = { replicaCount = var.keda.replicas.metrics_server }
    webhooks          = { replicaCount = var.keda.replicas.webhooks }
    serviceAccount = {
      operator = { create = true, name = local.keda_sa } # Pod Identity 연결과 같은 이름
    }
  })]
}
