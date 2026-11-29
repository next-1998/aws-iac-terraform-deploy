output "bucket" {
  description = "버킷 정보 (애플리케이션·CloudFront 단계가 씀)"
  value = {
    name       = module.bucket.id
    arn        = module.bucket.arn
    cloudfront = var.cloudfront
    oac_id     = try(module.oac[0].id, null) # CloudFront 배포 origin에 씀
    backup     = var.backup
  }
}

output "settings" {
  description = "주요 설정 (확인·테스트용)"
  value = {
    name            = local.name
    tags            = local.resource_tags
    statement_sids  = [for s in concat(local.baseline_statements, local.vpce_statements, local.cloudfront_statements, local.json_statements) : try(s.Sid, "")]
    json_statements = length(local.json_statements)
    log_prefix      = var.access_log && var.log_bucket != null ? "${local.base.vpc_name}/s3/${local.name}/" : null
    object_lock     = var.object_lock
    oac_name        = var.cloudfront ? "${local.np}-oac-${local.bucket_key}-01" : null
    vpce_only       = var.vpce_only
    exempt_roles    = local.exempt_role_arns
  }
}
