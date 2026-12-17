output "is_ecr" {
  description = "레지스트리가 ECR 주소인지"
  value       = local.is_ecr
}

output "same_ecr" {
  description = "같은 계정·리전 ECR인지"
  value       = local.same_ecr
}

output "cross_ecr" {
  description = "다른 계정·같은 리전 ECR인지 (DevOps 중앙 ECR 교차 계정 pull)"
  value       = local.cross_ecr
}

output "checked" {
  description = "실제로 확인했는지 (같은 리전 ECR = 같은 계정·다른 계정 모두. false면 확인 안 함 → missing이 비어 있음)"
  value       = local.checked
}

output "account" {
  description = "ECR 계정 ID (ECR이 아니면 null)"
  value       = local.account
}

output "prefix" {
  description = "ECR 저장소 이름 접두어 (레지스트리 경로 부분, 없으면 null)"
  value       = local.prefix
}

output "repos" {
  description = "키 → { repo (ECR 저장소 이름), tag }"
  value       = local.repos
}

output "missing" {
  description = "레지스트리에 없는 \"<저장소>:<태그>\" (정렬). 비어 있어야 함"
  value       = local.missing
}
