output "opensearch" {
  description = "컬렉션 정보 (name, arn, endpoint, host, dashboards_url, vpce_id, retention_days, kms_key_arn ...)"
  value       = length(module.opensearch) > 0 ? module.opensearch[0].contract : null
}

# 이름 32자 한도 (컬렉션·정책·VPC endpoint, AWS 한도). 접두어가 길면 opensearch.key를 줄임
output "opensearch_name_check" {
  value = local.enabled ? local.name_max_len : null

  precondition {
    condition     = local.names_ok
    error_message = "OpenSearch 이름이 32자를 넘습니다 (가장 긴 이름 ${local.name_max_len}자: 접두어 '${local.name_prefix}' ${length(local.name_prefix)}자 + '-vpce-aoss-01' 또는 '-os-<키>-enc'). opensearch.key를 줄이세요. 접두어만으로 넘으면 (19자 초과) 00-bootstrap naming이 길어 이 단계를 쓸 수 없습니다."
  }
}

# VPC endpoint 자리 (01-network VPC endpoint 서브넷·공용 SG). interface endpoint가 하나도 없으면 공용 SG가 없음
output "opensearch_vpce_check" {
  value = local.enabled ? local.vpce_ok : null

  precondition {
    condition     = local.vpce_ok
    error_message = "01-network에 VPC endpoint 서브넷 또는 공용 SG(sg-vpce)가 없습니다. 01-network interface_endpoints에 endpoint를 하나 이상 두세요 (공용 SG는 interface endpoint가 있을 때 만들어짐)."
  }
}
