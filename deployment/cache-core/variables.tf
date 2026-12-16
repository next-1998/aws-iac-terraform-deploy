variable "common" {
  description = "cache-common contract (network, kms_key_arn, subnet_group_name, access_cidrs, windows, alarms)"
  type        = any
}

variable "name" {
  description = "stack 이름 cache-<키> (복제 그룹 이름 <접두어>-cache-<키>-01)"
  type        = string
}

variable "engine" {
  description = "valkey (기본, Redis 호환) 또는 redis"
  type        = string
  default     = "valkey"

  validation {
    condition     = contains(["valkey", "redis"], var.engine)
    error_message = "engine은 valkey 또는 redis여야 합니다."
  }
}

variable "engine_version" {
  description = "엔진 버전 (예: valkey 8.1, redis 7.1). 주버전으로 파라미터 그룹 family를 정함"
  type        = string
}

variable "node_type" {
  type    = string
  default = "cache.t4g.micro"
}

variable "port" {
  type    = number
  default = 6379
}

variable "replicas" {
  description = "복제본 수 (0~5). 1 이상이면 자동 장애 조치 + Multi-AZ"
  type        = number
  default     = 0
}

variable "parameters" {
  description = "엔진 기본값에서 바꿀 파라미터 (name, value)"
  type = list(object({
    name  = string
    value = string
  }))
  default = []
}

variable "backup" {
  description = "자체 스냅샷 백업 (AWS Backup이 ElastiCache를 지원하지 않음). true면 매일 스냅샷"
  type        = bool
  default     = false
}

variable "backup_retention_days" {
  description = "스냅샷 보관 일수 (backup = true일 때, 1~35)"
  type        = number
  default     = 7
}

variable "snapshot_name" {
  description = "처음 만들 때 복원할 스냅샷 이름 (이후 변경은 무시)"
  type        = string
  default     = null
}

variable "allowed_cidrs" {
  description = "추가 허용 대역. 기본 허용은 태그 Access-cache 서브넷 대역"
  type        = list(string)
  default     = null
}

variable "protect" {
  description = "보호(운영): 삭제할 때 최종 스냅샷을 남김"
  type        = bool
  default     = false
}

variable "auto_minor_version_upgrade" {
  description = "마이너 버전 자동 업그레이드 (기본 끔)"
  type        = bool
  default     = false
}

variable "apply_immediately" {
  description = "변경을 바로 적용 (기본: 다음 유지 관리 시간)"
  type        = bool
  default     = false
}

variable "log_retention_days" {
  type    = number
  default = 14
}

variable "logs_kms_key_arn" {
  description = "로그 그룹 암호화 키 (00-bootstrap logs 키)"
  type        = string
  default     = null
}

variable "common_tags" {
  type    = map(string)
  default = {}
}

variable "sg_rules_csv" {
  description = "SG 규칙 CSV 내용 (테스트용). null이면 src/<name>.sg_rules.csv를 읽음 (없으면 추가 규칙 없음)"
  type        = string
  default     = null
}

variable "sg_rule_limit" {
  description = "SG 규칙 한도 (AWS 기본 60)"
  type        = number
  default     = 60
}

variable "project_access" {
  description = "프로젝트 수행자 접근자 목록(project_adm, project_dev)을 이 리소스 접근자 SG에 붙일지 (협의값, 스테이지에서 필수)"
  type        = bool
  default     = false
}

variable "environment" {
  description = "환경 (dev, stg, prd). CSV 파일 고르기: <이름>.<환경>.csv → 없으면 <이름>.csv. null이면 공통 파일만"
  type        = string
  default     = null
}
