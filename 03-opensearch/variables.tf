############################################################
# 03-opensearch 입력
############################################################

variable "opensearch" {
  description = <<-EOT
    OpenSearch Serverless 컬렉션 (로그 검색용, 선택 기능). null(기본)이면 아무것도 만들지 않음
      key              : 컬렉션 키. 이름 <접두어>-os-<키>-01 (기본 log)
      retention_days   : 인덱스 보관 일수 (기본 14 = CloudWatch와 같게. 오래된 로그는 S3)
      standby_replicas : 대기 복제본 (비우면 operation_mode = "enable"일 때 켬. 켜면 비용 약 2배)
      admin_role_arns  : 관리자 IAM 역할 (조회·관리·Dashboards). Terraform 실행 역할은 자동 등록
  EOT
  type = object({
    key              = optional(string, "log")
    retention_days   = optional(number, 14)
    standby_replicas = optional(bool)
    admin_role_arns  = optional(list(string), [])
  })
  default = null

  validation {
    condition     = var.opensearch == null || can(regex("^[a-z][a-z0-9]{0,5}$", var.opensearch.key))
    error_message = "opensearch.key는 소문자로 시작하는 소문자·숫자 6자 이하여야 합니다 (이름 32자 한도)."
  }
  validation {
    condition     = var.opensearch == null || try(var.opensearch.retention_days >= 1 && var.opensearch.retention_days <= 3650, false)
    error_message = "opensearch.retention_days는 1~3650이어야 합니다."
  }
}

variable "kms_key_administrators" {
  description = "OpenSearch 키 관리자 IAM ARN 목록 (비우면 계정 root 정책으로만 관리)"
  type        = list(string)
  default     = []
}
