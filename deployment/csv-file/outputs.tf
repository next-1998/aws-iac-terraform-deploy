output "content" {
  description = "고른 파일 내용 (파일이 없으면 빈 문자열). 줄바꿈·BOM 정리는 쓰는 쪽에서"
  value       = local.exists ? file(local.chosen) : ""

  precondition {
    condition     = length(local.unknown) == 0
    error_message = "${coalesce(var.label, local.dir)}: 환경 이름 규칙에 맞지 않는 CSV ${join(", ", local.unknown)} — <이름>.<환경>.csv의 환경은 ${join(", ", var.environments)} (예시는 <이름>.example.csv)"
  }
}

output "file" {
  description = "고른 파일 이름 (예: databases.prd.csv). 파일이 없으면 null"
  value       = local.exists ? basename(local.chosen) : null
}

output "path" {
  description = "고른 파일 경로 (파일이 없어도 공통 파일 경로)"
  value       = local.chosen
}
