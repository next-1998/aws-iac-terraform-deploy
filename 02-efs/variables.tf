variable "kms_key_administrators" {
  description = "EFS 키 관리자 IAM ARN 목록 (비우면 계정 root 정책으로만 관리)"
  type        = list(string)
  default     = []
}

variable "efs_placement" {
  description = <<-EOT
    EFS 위치 협의값 (필수): 고객과 정한 EFS 대역
      routable : 사내망에서 EFS에 직접 마운트 (회사 대역 사용)
      internal : 내부 대역 100.64.0.0/16 (VPC 안 서버만 마운트. 회사 대역 절약)
    실제 마운트 서브넷(태그 Use-efs 서브넷 또는 efs_subnet_cidrs)이 이 값과 다르면 plan에서 이유와 고치는 방법을 보여 주고 막음
  EOT
  type        = string

  validation {
    condition     = contains(["routable", "internal"], var.efs_placement)
    error_message = "efs_placement는 routable(사내망 직접 마운트) 또는 internal(내부 대역 100.64.0.0/16)이어야 합니다."
  }
}

variable "efs_subnet_cidrs" {
  description = "EFS 자기 서브넷 CIDR (AZ 끝 글자 → CIDR). 태그 Use-efs 서브넷(01-network purpose_subnets 등)이 AZ마다 있으면 쓰지 않음. 둘 다 없으면 plan에서 막힘"
  type        = map(string)
  default     = null
}

variable "efs" {
  description = "EFS 파일 시스템 목록 (키 → 설정, deployment/efs-core). 비우면 만들지 않음. 이름 <접두어>-efs-<키>-01"
  type = map(object({
    ia_days          = optional(number, 30)   # IA 이동 (1, 7, 14, 30, 60, 90, 180, 270, 365일). null이면 끔
    backup           = optional(bool, true)   # AWS Backup daily (태그 Backup-daily)
    allowed_cidrs    = optional(list(string)) # 추가 허용 대역 (기본: 태그 Access-efs 서브넷)
    performance_mode = optional(string, "generalPurpose")
    throughput_mode  = optional(string, "elastic")
  }))
  default = {}

  validation {
    condition     = alltrue([for k, v in var.efs : can(regex("^[a-z][a-z0-9]{0,11}$", k))])
    error_message = "efs의 키는 소문자로 시작하는 소문자·숫자 12자 이하여야 합니다 (하이픈 불가)."
  }
  validation {
    condition     = alltrue([for k, v in var.efs : contains([0, 1, 7, 14, 30, 60, 90, 180, 270, 365], v.ia_days)])
    error_message = "efs의 ia_days는 0(끔) 또는 1, 7, 14, 30, 60, 90, 180, 270, 365 중 하나여야 합니다 (AWS가 정한 값)."
  }
}
