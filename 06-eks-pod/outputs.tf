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
