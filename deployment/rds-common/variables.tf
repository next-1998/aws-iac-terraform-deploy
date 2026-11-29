############################################################
# rds-common 입력 (03-database가 넘김)
############################################################
variable "network" {
  description = "01-network contract (Parameter Store /iac/<site>/01-network/* 묶음을 합친 값)"
  type        = any
}

variable "name" {
  description = "stack 이름 (리소스 이름·태그에 사용)"
  type        = string
  default     = "rds-common"
}

variable "common_tags" {
  description = "사이트 공통 선택 태그"
  type        = map(string)
  default     = {}
}

variable "central_kms_key_arns" {
  description = "조직 중앙 계정 CMK (용도 → 키 ARN). rds가 있으면 이 계정에 RDS 키를 만들지 않고 그 키를 씀"
  type        = map(string)
  default     = {}
}

variable "kms_key_administrators" {
  description = "RDS 키 관리자 (IAM role/user ARN). 비우면 계정 root 정책으로만 관리"
  type        = list(string)
  default     = []
}

variable "protect_kms_keys" {
  description = "RDS 키 삭제 보호 (단계 루트 operation_mode / deletion_protection.kms_keys). true면 삭제 불가, 대기 30일"
  type        = bool
  default     = false
}

variable "enable_enhanced_monitoring" {
  description = "향상된 모니터링 역할 생성 (DB 중 monitoring_interval > 0이 하나라도 있으면 03-database가 켬)"
  type        = bool
  default     = false
}

variable "enable_nlb_sync" {
  description = "NLB 대상 동기화 Lambda 생성 (NLB를 쓰는 DB가 하나라도 있으면 03-database가 켬)"
  type        = bool
  default     = false
}

variable "shared_nlb" {
  description = "공유 NLB (null이면 만들지 않음). nlb.mode = shared인 DB가 리스너(DB port)를 붙임. private_ips: AZ → 고정 IP (비우면 AWS가 정하고 NLB를 지울 때까지 유지)"
  type = object({
    private_ips = optional(map(string), {})
  })
  default = null
}

variable "logs_kms_key_arn" {
  description = "동기화 Lambda 로그 그룹 암호화 키 (00-bootstrap logs 키)"
  type        = string
  default     = null
}

variable "protect_nlb" {
  description = "NLB 삭제 보호 (operation_mode / deletion_protection.rds)"
  type        = bool
  default     = false
}

variable "enable_nlb_any" {
  description = "NLB를 쓰는 DB가 하나라도 있는지 (03-database가 켬). 켜면 NLB 서브넷(태그 Use-nlb)을 조회"
  type        = bool
  default     = false
}

variable "placement" {
  description = "DB 위치 협의값: routable (사내망에서 직접 접속) | internal (내부 대역 100.64.0.0/16, VPC 안만. 사내망은 NLB로). 실제 DB 서브넷 대역이 다르면 plan에서 막음"
  type        = string

  validation {
    condition     = contains(["routable", "internal"], var.placement)
    error_message = "placement(db_placement)는 routable 또는 internal이어야 합니다."
  }
}

variable "windows" {
  description = "백업·유지 관리 시간 (UTC). 03-database db_windows. rds-core·aurora-core가 contract로 받음"
  type = object({
    backup      = string
    maintenance = string
  })
}

variable "alarms" {
  description = "DB 기본 경보 설정 (03-database db_alarms + topic_arn = 02-shared 알림 토픽, 없으면 null)"
  type = object({
    enabled              = bool
    cpu_percent          = number
    free_storage_percent = number
    freeable_memory_mb   = number
    connections          = optional(number)
    topic_arn            = optional(string)
  })
}

variable "operation" {
  description = "운영 모드인지 (operation_mode = \"enable\"). 운영 모드면 01-network 접근자 목록 중 operation = false인 목록(project_adm, project_dev 등)을 SG 기본 규칙에서 뺌"
  type        = bool
  default     = false
}

variable "log_bucket" {
  description = "NLB 접근 로그를 받을 버킷 이름 (00-bootstrap 로그 버킷 또는 중앙 로그 버킷). 로그는 항상 구성"
  type        = string
  default     = null
}
