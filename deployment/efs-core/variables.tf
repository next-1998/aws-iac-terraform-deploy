variable "common" {
  description = "efs-common contract (network, kms_key_arn, mount_subnet_ids, access_cidrs)"
  type        = any
}

variable "name" {
  description = "stack 이름 efs-<키> (파일 시스템 이름 <접두어>-efs-<키>-01)"
  type        = string
}

variable "ia_days" {
  description = "이 기간 동안 접근하지 않은 파일은 IA(저렴한 저장 등급)로 (1, 7, 14, 30, 60, 90, 180, 270, 365일). 0이면 끔"
  type        = number
  default     = 30

  validation {
    condition     = contains([0, 1, 7, 14, 30, 60, 90, 180, 270, 365], var.ia_days)
    error_message = "ia_days는 0(끔) 또는 1, 7, 14, 30, 60, 90, 180, 270, 365 중 하나여야 합니다."
  }
}

variable "backup" {
  description = "AWS Backup daily (태그 Backup-daily = true)"
  type        = bool
  default     = true
}

variable "allowed_cidrs" {
  description = "추가 허용 대역 (NFS 2049). 기본 허용은 태그 Access-efs 서브넷 대역"
  type        = list(string)
  default     = null
}

variable "performance_mode" {
  type    = string
  default = "generalPurpose"
}

variable "throughput_mode" {
  type    = string
  default = "elastic"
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
