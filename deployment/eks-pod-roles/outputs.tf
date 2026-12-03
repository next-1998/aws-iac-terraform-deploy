output "role_arns" {
  description = "Pod Identity 역할 키 → ARN (정책을 붙인 뒤의 값)"
  value       = local.pod_role_arns
}
