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

output "apps" {
  description = "배포한 앱 → { namespace, image, service, ingress, pdb }. 앱이 없으면 null"
  value       = local.apps_ok ? module.apps[0].apps : null

  precondition {
    condition     = length(local.apps_errors) == 0
    error_message = "07-eks-app 앱: ${join(" / ", local.apps_errors)}"
  }
}

output "images" {
  description = "앱 이미지 (레지스트리, 확인 여부). 반입 목록으로 씀"
  value = local.apps_on ? {
    registry = local.registry
    refs     = { for k, a in var.apps : "app:${k}" => a.image }
    verified = local.same_ecr
  } : null
}
