output "cache" {
  description = "접속 정보 (03-compute 등 애플리케이션이 씀). AUTH 토큰 값은 넣지 않음 (규칙: 복제 그룹 이름과 같음)"
  value = {
    id               = module.cache.id
    primary_endpoint = module.cache.primary_endpoint
    reader_endpoint  = module.cache.reader_endpoint
    port             = module.cache.port
    engine           = var.engine
    sg_id            = module.sg.securitygroup_id
    tls              = true
    auth_token_rule  = "replication group id"
    backup           = var.backup
  }
}

output "settings" {
  description = "주요 설정 (확인·테스트용)"
  value = {
    name                 = local.id
    sg_name              = "${local.np}-sg-cache${local.cache_key}-01"
    parameter_group_name = "${local.np}-cache-pagrp-${local.ver_code}-${local.cache_key}-01"
    family               = local.engine_family
    log_groups           = [for t in local.log_types : "/${local.base.vpc_name}/cache/${local.id}/${t}"]
    allowed_cidrs        = local.allowed_cidrs
    snapshot_retention   = var.backup ? var.backup_retention_days : 0
    alarm_names          = sort(flatten([for n, node in local.alarm_nodes : [for m, a in local.alarm_metrics : "${local.np}-alm-cache${local.cache_key}${n}-${m}-01"]]))
    name_ok              = length(local.id) <= 40 && length(local.auth_token) >= 16
    access_lists         = sort(keys(local.access_lists)) # 접근자 SG에 들어간 접근자 목록
    access_sg_name       = length(local.access_lists) > 0 ? "${local.np}-sg-cache${local.cache_key}acc-01" : null
  }
}
