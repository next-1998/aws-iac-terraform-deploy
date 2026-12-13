output "role_arns" {
  description = "Pod Identity 역할 키 → ARN (정책을 붙인 뒤의 값)"
  value       = local.pod_role_arns
}

output "inline_policies" {
  description = "역할 키 → 인라인 정책 JSON (템플릿을 쓴 역할만, 확인·테스트용)"
  value       = { for k, r in var.pod_roles : k => templatefile("${path.module}/policies/pod-${r.template}.json.tftpl", local.pod_template_vars) if r.template != null }
}
