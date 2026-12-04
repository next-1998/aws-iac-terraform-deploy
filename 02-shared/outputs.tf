output "certificate_arn" {
  value = module.shared_common.certificate_arn
}

output "alarm_topic_arn" {
  value = module.shared_common.alarm_topic_arn
}

output "parameters" {
  description = "다음 단계가 읽는 Parameter Store 경로"
  value       = values(module.contract.names)
}

output "backup" {
  description = "AWS Backup (볼트, 태그 키, 플랜). 대상 리소스에 태그 Backup-<플랜> = true"
  value       = try(module.backup[0].contract, null)
}

output "ec2_ops" {
  description = "EC2 운영 Lambda (EBS 자동 증설, 주말 중지) 상태. 켜지 않으면 null"
  value       = local.ops_enabled ? module.ec2_ops.status : null

  precondition {
    condition     = length(module.ec2_ops.errors) == 0
    error_message = "EC2 운영 Lambda: ${join(" / ", module.ec2_ops.errors)}"
  }
  precondition {
    # Lambda VPC ENI가 VPC endpoint 서브넷 IP를 AZ마다 1개 씀. 예전 01-network 계약(용량 값 없음)은 검사 생략
    condition     = !local.ops_enabled || try(local.network.endpoints.vpce_capacity, null) == null || try(local.network.endpoints.vpce_capacity - length(local.network.endpoints.interface), 1) >= 1
    error_message = "VPC endpoint 서브넷에 EC2 운영 Lambda가 쓸 IP 자리가 없습니다 (용량 ${try(local.network.endpoints.vpce_capacity, 0)}, interface endpoint ${length(try(local.network.endpoints.interface, []))}개). 01-network vpce_reserved_ips에 1을 더하고 vpce 서브넷을 키우세요."
  }
}
