output "apps" {
  description = "앱 → { namespace, image, service, ingress, pdb }"
  value = { for k, a in var.apps : k => {
    namespace = kubernetes_deployment_v1.this[k].metadata[0].namespace
    image     = a.image
    service   = contains(keys(local.with_port), k) ? "${k}.${a.namespace}.svc:${a.port}" : null
    ingress   = contains(keys(local.with_ingress), k) ? { host = a.ingress.host, path = a.ingress.path, scheme = a.ingress.scheme } : null
    pdb       = contains(keys(local.with_pdb), k)
  } }
}

output "settings" {
  description = "주요 설정 (확인·테스트용: 테스트가 모듈 안 리소스를 직접 못 봄)"
  value = {
    namespaces          = var.namespaces
    containers          = local.containers
    node_selector       = var.placement.node_selector
    services            = sort(keys(local.with_port))
    ingresses           = sort(keys(local.with_ingress))
    ingress_annotations = local.ingress_annotations
    pdbs                = sort(keys(local.with_pdb))
    # 실제 Deployment의 Pod·컨테이너 runAsNonRoot (컨테이너 값이 Pod 값을 덮음, 2026-12-14 실계정 확인)
    run_as_non_root = { for k, d in kubernetes_deployment_v1.this : k => {
      pod       = d.spec[0].template[0].spec[0].security_context[0].run_as_non_root
      container = d.spec[0].template[0].spec[0].container[0].security_context[0].run_as_non_root
    } }
  }
}
