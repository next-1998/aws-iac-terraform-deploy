variable "network" {
  description = "01-network contract (base, subnets, routing, endpoints)"
  type        = any
}

variable "name" {
  description = "stack 이름 (Stack·ResourceKey 태그)"
  type        = string
  default     = "cache-common"
}

variable "placement" {
  description = "캐시 위치 협의값: routable | internal (100.64.0.0/16). 실제 캐시 서브넷 대역이 다르면 03-cache가 plan에서 막음"
  type        = string

  validation {
    condition     = contains(["routable", "internal"], var.placement)
    error_message = "placement(cache_placement)는 routable 또는 internal이어야 합니다."
  }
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

variable "windows" {
  description = "유지 관리·스냅샷 시간 (UTC). 03-cache cache_windows"
  type = object({
    maintenance = string
    snapshot    = string
  })
}

variable "alarms" {
  description = "캐시 기본 경보 (03-cache cache_alarms + topic_arn = 02-shared 알림 토픽, 없으면 null)"
  type = object({
    enabled            = bool
    engine_cpu_percent = number
    memory_percent     = number
    evictions          = number
    connections        = optional(number)
    topic_arn          = optional(string)
  })
}

variable "operation" {
  description = "운영 모드인지 (operation_mode = \"enable\"). 운영 모드면 01-network 접근자 목록 중 operation = false인 목록(project_adm, project_dev 등)을 SG 기본 규칙에서 뺌"
  type        = bool
  default     = false
}
