variable "buckets" {
  description = "업무용 버킷 목록 (키 → 설정, deployment/s3-core). 비우면 만들지 않음. 이름 <접두어>-s3-<키>-01"
  type = map(object({
    backup          = optional(bool, false)           # AWS Backup daily + pitr (태그)
    noncurrent_days = optional(number, 30)            # 이전 버전 보관 일수 (null이면 계속)
    transition_days = optional(number)                # 이 일수 뒤 storage_class로 이동 (null이면 안 함)
    storage_class   = optional(string, "STANDARD_IA") # STANDARD_IA | INTELLIGENT_TIERING | GLACIER_IR | GLACIER | DEEP_ARCHIVE
    expiration_days = optional(number)                # 이 일수 뒤 삭제 (null이면 안 함)
    object_lock = optional(object({                   # 객체 잠금 (만들 때만 켤 수 있음)
      mode = string                                   # GOVERNANCE | COMPLIANCE
      days = number
    }))
    cloudfront = optional(bool, false) # CloudFront 원본으로 쓸지 (태그 Use-cloudfront)
    access_log = optional(bool, true)  # 서버 접근 로그 (00-bootstrap 로그 버킷)
    vpce_only  = optional(bool, false) # VPC 엔드포인트 전용 (기본 끔. 켜면 Terraform·백업·admin_role_arns 역할, AWS 서비스만 예외)
  }))
  default = {}

  validation {
    condition     = alltrue([for k, v in var.buckets : can(regex("^[a-z][a-z0-9]{0,11}$", k))])
    error_message = "buckets의 키는 소문자로 시작하는 소문자·숫자 12자 이하여야 합니다 (하이픈 불가)."
  }
  validation {
    condition     = alltrue([for k, v in var.buckets : contains(["STANDARD_IA", "INTELLIGENT_TIERING", "GLACIER_IR", "GLACIER", "DEEP_ARCHIVE"], v.storage_class)])
    error_message = "storage_class는 STANDARD_IA, INTELLIGENT_TIERING, GLACIER_IR, GLACIER, DEEP_ARCHIVE 중 하나여야 합니다."
  }
  validation {
    condition     = alltrue([for k, v in var.buckets : v.object_lock == null || try(contains(["GOVERNANCE", "COMPLIANCE"], v.object_lock.mode) && v.object_lock.days >= 1, false)])
    error_message = "object_lock은 { mode = GOVERNANCE | COMPLIANCE, days >= 1 }이어야 합니다."
  }
}

variable "admin_role_arns" {
  description = <<-EOT
    버킷 차단(vpce_only, 접근 정책 JSON의 {exempt_roles}) 예외로 넣을 사이트 관리 역할 ARN (콘솔에서 S3를 보는 관리자 등)
    Terraform 실행 역할과 AWS Backup 역할(<접두어>-role-backup-01)은 자동으로 들어감. 빠지면 그 역할은 콘솔에서도 버킷이 안 보임
  EOT
  type        = list(string)
  default     = []
}
