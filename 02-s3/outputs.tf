output "s3" {
  description = "버킷 정보 (키 → { name, arn, cloudfront, oac_id, backup })"
  value       = local.s3_all
}

output "s3_kms_key_arn" {
  value = local.s3_kms_key_arn
}

# 접근 정책 JSON 검사 (버킷마다 문장 수. JSON이 잘못되면 s3-core가 막음)
output "policy_check" {
  value = { for k, m in module.bucket : k => m.policy_check }
}

# VPC 엔드포인트 전용 버킷이 있으면 01-network S3 gateway endpoint가 있어야 함
output "vpce_check" {
  value = try(local.network.endpoints.gateway.s3, null)

  precondition {
    condition     = !anytrue([for k, v in local.all_buckets : v.vpce_only]) || try(local.network.endpoints.gateway.s3, "") != ""
    error_message = "vpce_only = true인 버킷이 있는데 01-network에 S3 gateway endpoint가 없습니다: ${join(", ", [for k, v in local.all_buckets : k if v.vpce_only])}. 01-network gateway_endpoints에 s3를 넣거나 vpce_only를 끄세요."
  }
}
