############################################################
# 02-shared 입력
############################################################
variable "enable_certificate" {
  description = "사이트 ACM 인증서 생성 여부. 01-network에 root_domain이 있어야 하고, 폐쇄망(public 존 없음)이면 계정에 public 존 root_domain이 있어야 함. 없으면 false"
  type        = bool
  default     = true
}

variable "alarm_emails" {
  description = "알림을 받을 이메일 (넣으면 SNS 토픽 생성, 구독 확인 메일을 수락해야 동작)"
  type        = list(string)
  default     = []
}

variable "enable_backup" {
  description = "AWS Backup 구성 여부 (볼트·플랜·IAM 역할·백업 키). 서드파티 백업을 쓰는 사이트는 false (리소스의 Backup 태그는 남아도 무시됨). 볼트·플랜은 무료, 백업 데이터 저장량만큼 과금"
  type        = bool
  default     = true
}

variable "backup_plans" {
  description = <<-EOT
    백업 플랜 (플랜 이름 → 규칙). 백업 종류마다 플랜 하나 (규칙 하나). 볼트는 하나 (<접두어>-bku-vault-main-01)
    대상: 리소스 태그 Backup-<플랜> = true 이고 Site = <site>인 리소스 (여러 플랜이면 태그도 여러 개: Backup-daily = true, Backup-pitr = true)
    원칙: AWS Backup이 지원하는 리소스는 AWS Backup만 사용 (지원하지 않을 때만 자체 백업)
      schedule                : cron(분 시 일 월 요일 년), timezone 기준 (기본 Asia/Seoul)
      retention_days          : 보관 일수
      cold_storage_after_days : 콜드 스토리지로 옮길 일수 (EBS·EFS·DynamoDB 등 지원 유형만, 보관 일수 ≥ 이 값 + 90)
      continuous_backup       : 시점 복구(PITR)용 연속 백업 (RDS·S3 등, 보관 최대 35일)
  EOT
  type = map(object({
    schedule                = string
    timezone                = optional(string, "Asia/Seoul")
    retention_days          = number
    cold_storage_after_days = optional(number)
    continuous_backup       = optional(bool, false)
  }))
  default = {
    daily   = { schedule = "cron(0 3 * * ? *)", retention_days = 7 }                           # 매일 03:00, 7일 보관
    monthly = { schedule = "cron(0 3 1 * ? *)", retention_days = 365 }                         # 매월 1일 03:00, 12개월 보관
    pitr    = { schedule = "cron(0 3 * * ? *)", retention_days = 7, continuous_backup = true } # 시점 복구 7일 (RDS·S3)
  }
  validation {
    condition     = alltrue([for k, p in var.backup_plans : p.cold_storage_after_days == null || p.retention_days >= coalesce(p.cold_storage_after_days, 0) + 90])
    error_message = "콜드 스토리지를 쓰면 보관 일수(retention_days)가 이동 일수(cold_storage_after_days) + 90 이상이어야 합니다."
  }
  validation {
    condition     = alltrue([for k, p in var.backup_plans : !p.continuous_backup || p.retention_days <= 35])
    error_message = "연속 백업(continuous_backup)은 보관 일수가 35일 이하여야 합니다."
  }
  validation {
    condition     = alltrue([for k, p in var.backup_plans : can(regex("^[a-z0-9-]{1,20}$", k))])
    error_message = "플랜 이름(태그 값)은 소문자, 숫자, '-'로 20자 이하여야 합니다."
  }
}

variable "backup_vault_lock" {
  description = "백업 볼트 잠금 (null이면 안 함, 기본). 켜면 보관 기간 전에는 누구도 백업을 지울 수 없고, changeable_for_days가 지나면 해제 불가 (Compliance)"
  type = object({
    min_retention_days  = number
    max_retention_days  = optional(number)
    changeable_for_days = optional(number)
  })
  default = null
}

############################################################
# EC2 운영 Lambda (deployment/ec2-ops, 2026-12-04 03-compute에서 이동)
#   서비스용 EC2(03-compute)와 EKS 관리 서버(04-eks)가 같이 씀. 대상은 서버마다 켬 (auto_grow, weekend_stop_enable)
#   01-network VPC endpoint 서브넷에서 실행 → 켜면 AZ마다 IP 1개 사용 (01-network vpce_reserved_ips에 1을 더함. OpenSearch도 쓰면 2)
############################################################
variable "ebs_auto_grow" {
  description = <<-EOT
    EBS 자동 증설 Lambda (디스크 사용률 알람 → 볼륨 크기 늘림 → 파일시스템 확장 → 알림 토픽). 서버 볼륨의 auto_grow가 이 Lambda를 씀
    01-network interface_endpoints에 ec2, ssm, monitoring(+ alarm_emails가 있으면 sns)이 있어야 함
  EOT
  type = object({
    enabled            = optional(bool, false)
    retry_schedule     = optional(string, "rate(1 hour)") # 6시간 대기 등으로 못 늘린 알람을 다시 확인하는 주기
    log_retention_days = optional(number, 14)
  })
  default = {}
}

variable "ec2_weekend_stop" {
  description = <<-EOT
    EC2 주말 중지 Lambda (태그 WEEKEND_STOP_ENABLE = true 서버를 중지·시작). 서버마다 weekend_stop_enable로 켬
    schedule_enabled가 true가 되기 전까지는 실행되지 않음 (협의 전 임시 값). 01-network interface_endpoints에 "ec2" 필요
  EOT
  type = object({
    enabled            = optional(bool, false)
    schedule_enabled   = optional(bool, false)
    stop_schedule      = optional(string, "cron(0 21 ? * FRI *)")
    start_schedule     = optional(string, "cron(0 7 ? * MON *)")
    timezone           = optional(string, "Asia/Seoul")
    dry_run            = optional(bool, false)
    log_retention_days = optional(number, 14)
  })
  default = {}
}
