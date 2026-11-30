output "cluster" {
  value = {
    name                      = module.cluster.name
    arn                       = module.cluster.arn
    version                   = module.cluster.version
    endpoint                  = module.cluster.endpoint
    certificate_authority     = module.cluster.certificate_authority
    service_ipv4_cidr         = module.cluster.service_ipv4_cidr
    cluster_security_group_id = module.cluster.cluster_security_group_id
    oidc_provider_arn         = module.oidc.arn
    oidc_provider             = module.oidc.url
    admins                    = { for k, m in module.access_policy : k => m.principal_arn }
  }
}

output "ready_cluster_name" {
  description = "노드보다 먼저 깔 addon까지 만든 뒤의 클러스터 이름 (노드그룹이 이 값을 받음)"
  value       = length(module.addon) > 0 ? one(distinct([for k, m in module.addon : m.cluster_name])) : module.cluster.name
}

output "addons" {
  value = { for k, m in module.addon : k => m.version }
}
