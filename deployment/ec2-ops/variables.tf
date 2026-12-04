variable "network" {
  description = "01-network contract (base, endpoints 필요)"
  type        = any
}

variable "name" {
  description = "stack 이름 (Stack 태그, ResourceKey)"
  type        = string
  default     = "ec2-ops"
}

variable "common_tags" {
  description = "tfvars에서 정의하는 사이트 공통 태그"
  type        = map(string)
  default     = {}
}

variable "subnet_ids" {
  description = "Lambda를 둘 서브넷 (AZ → ID). 02-shared는 01-network VPC endpoint 서브넷"
  type        = map(string)
  default     = {}
}

variable "logs_kms_key_arn" {
  description = "Lambda 로그 그룹 암호화 CMK (00-bootstrap logs 키). null이면 CloudWatch Logs 기본 암호화"
  type        = string
  default     = null
}

variable "alarm_topic_arn" {
  description = "EBS 자동 증설 결과 알림 SNS (02-shared 알림 토픽). null이면 알림 없음"
  type        = string
  default     = null
}

############################################################
# EBS 자동 증설 (ebs_grow.tf)
#   디스크 사용률 알람(ec2-<용도>가 만듦) → Lambda: 볼륨 크기 늘림 → SSM: 파일시스템 확장 → SNS 알림
#   01-network interface_endpoints에 ec2, ssm, monitoring(+ 알림 시 sns)이 있어야 함
############################################################
variable "ebs_auto_grow" {
  description = "EBS 자동 증설 Lambda"
  type = object({
    enabled            = optional(bool, false)
    retry_schedule     = optional(string, "rate(1 hour)") # 6시간 대기 등으로 못 늘린 알람을 다시 확인하는 주기
    log_retention_days = optional(number, 14)
  })
  default = {}
}

############################################################
# 주말 중지 (weekend_stop.tf) — 협의 후 적용
#   스케줄은 schedule_enabled = true가 되기 전까지 실행되지 않음 (임시 값)
#   대상은 EC2 태그 WEEKEND_STOP_ENABLE = "true" (ec2-<용도>의 weekend_stop_enable)
#   01-network interface_endpoints에 "ec2"가 있어야 함
############################################################
variable "weekend_stop" {
  description = "주말 중지 Lambda (스케줄은 임시 값, 협의 후 변경)"
  type = object({
    enabled            = optional(bool, false)
    schedule_enabled   = optional(bool, false)
    stop_schedule      = optional(string, "cron(0 21 ? * FRI *)")
    start_schedule     = optional(string, "cron(0 7 ? * MON *)")
    timezone           = optional(string, "Asia/Seoul")
    dry_run            = optional(bool, false)
    log_retention_days = optional(number, 14) # CloudWatch 보관 (장기 보관은 S3로 내보냄: 00-bootstrap)
  })
  default = {}
}
