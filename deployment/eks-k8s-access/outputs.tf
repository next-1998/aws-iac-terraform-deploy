output "errors" {
  description = "입력 오류 (비어 있어야 함). 단계 루트가 output precondition으로 막음"
  value       = local.errors
}

output "connection" {
  description = "kubernetes/helm provider 접속 값 { host, cluster_ca_certificate(PEM), exec = { api_version, command, args } }. 오류가 있으면 null"
  value = length(local.errors) > 0 ? null : {
    host                   = var.cluster.endpoint
    cluster_ca_certificate = base64decode(var.cluster.certificate_authority)
    exec = {
      api_version = "client.authentication.k8s.io/v1beta1"
      command     = "aws"
      args        = local.token_args
    }
  }
}

output "cluster" {
  description = "클러스터 값 (06·07이 쓰는 것만)"
  value = {
    name              = local.cluster_name
    version           = try(var.cluster.version, null)
    arn               = try(var.cluster.arn, null)
    oidc_provider_arn = try(var.cluster.oidc_provider_arn, null)
    oidc_provider     = try(var.cluster.oidc_provider, null)
  }
}

output "placement" {
  description = <<-EOT
    Pod 배치 값 (05-eks-node placement 기준. 관리 노드가 따로 없으면 모두 빈 값 → 같은 노드 공유)
      mgmt: 관리용 Pod (06-eks-pod) nodeSelector + toleration (관리 노드 taint 허용)
      svc : 서비스용 Pod (07-eks-app) nodeSelector만
  EOT
  value = {
    separated = local.separated
    label_key = try(local.placement.label_key, "iac/role")
    mgmt = {
      node_selector = local.separated ? local.placement.mgmt_selector : {}
      tolerations   = local.separated ? local.placement.mgmt_tolerations : []
    }
    svc = {
      node_selector = local.separated ? local.placement.svc_selector : {}
      tolerations   = []
    }
  }
}
