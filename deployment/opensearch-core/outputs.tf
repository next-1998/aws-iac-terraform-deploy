output "contract" {
  description = "다음 단계(04-eks 등)가 읽는 값 (Parameter Store /iac/<site>/03-opensearch/opensearch)"
  value = {
    key             = var.key
    name            = module.collection.name
    arn             = module.collection.arn
    endpoint        = module.collection.endpoint
    host            = trimprefix(module.collection.endpoint, "https://")
    dashboards_url  = module.collection.dashboard_endpoint
    vpce_id         = module.vpc_endpoint.id
    retention_days  = var.retention_days
    kms_key_arn     = local.os_kms_key_arn
    kms_key_source  = local.local_os_key ? "local" : "central"
    standby_enabled = var.standby_replicas
  }
}

output "names" {
  description = "이름 (03-opensearch가 32자 한도를 검사)"
  value       = local.names
}

output "settings" {
  description = "정해진 설정 (테스트·확인용)"
  value = {
    type             = "TIMESERIES"
    standby_replicas = var.standby_replicas
    retention        = "${var.retention_days}d"
    admin_principals = var.admin_principal_arns
    kms_key_arn      = local.os_kms_key_arn
    local_kms_key    = local.local_os_key
    vpce_subnet_ids  = local.vpce_subnet_ids
    vpce_sg_id       = local.vpce_sg_id
  }
}

output "vpce_ready" {
  description = "01-network에 VPC endpoint 서브넷·공용 SG가 있는지"
  value       = length(local.vpce_subnet_ids) == length(local.azs) && local.vpce_sg_id != null
}
