output "cluster" {
  description = "접속한 클러스터 (이름, 버전 등)와 API 서버 버전"
  value = local.access_ok ? merge(module.eks_access[0].cluster, {
    server_version = data.kubernetes_server_version.this[0].version
  }) : null

  precondition {
    condition     = length(local.access_errors) == 0
    error_message = "EKS 접속 값 오류: ${join(" / ", local.access_errors)}"
  }
}

output "placement" {
  description = "Pod 배치 값 (관리용 = mgmt, 서비스용 = svc). 관리 노드가 따로 없으면 빈 값"
  value       = local.enabled ? module.eks_access[0].placement : null
}

output "platform" {
  description = "기반 구성요소 (계약 platform과 같음). 아무것도 켜지 않았으면 null"
  value       = local.platform_on ? module.platform[0].platform : null

  precondition {
    condition     = length(local.platform_errors) == 0
    error_message = "06-eks-pod 기반 구성요소: ${join(" / ", local.platform_errors)}"
  }
}

output "images" {
  description = "켠 구성요소가 쓰는 이미지·차트 (레지스트리 아래 경로:태그). 반입 목록으로 씀"
  value = local.enabled && local.needs_images ? {
    registry = local.registry
    refs     = local.required_refs
    charts   = var.chart_source == "local" ? local.local_charts : null
    verified = local.same_ecr
  } : null
}
