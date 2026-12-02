variable "network" {
  description = "01-network contract (base, subnets, endpoints)"
  type        = any
}

variable "name" {
  description = "stack 이름 (Stack·ResourceKey 태그)"
  type        = string
  default     = "opensearch-core"
}

variable "key" {
  description = "컬렉션 키. 이름 <접두어>-os-<키>-01"
  type        = string
}

variable "retention_days" {
  description = "인덱스 보관 일수 (lifecycle 정책)"
  type        = number
}

variable "standby_replicas" {
  description = "대기 복제본 (true = 다른 AZ 복제본, 비용↑)"
  type        = bool
}

variable "admin_principal_arns" {
  description = "관리자 IAM 역할 ARN (data access 정책: 컬렉션·모든 인덱스 관리, Dashboards). Terraform 실행 역할은 03-opensearch가 넣음"
  type        = list(string)
}

variable "central_kms_key_arns" {
  type    = map(string)
  default = {}
}

variable "kms_key_administrators" {
  type    = list(string)
  default = []
}

variable "protect_kms_keys" {
  type    = bool
  default = false
}

variable "common_tags" {
  type    = map(string)
  default = {}
}
