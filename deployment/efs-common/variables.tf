variable "network" {
  description = "01-network contract (base, subnets, routing, endpoints)"
  type        = any
}

variable "name" {
  description = "stack 이름 (Stack·ResourceKey 태그)"
  type        = string
  default     = "efs-common"
}

variable "placement" {
  description = "EFS 위치 협의값: routable | internal (100.64.0.0/16). 실제 마운트 서브넷 대역이 다르면 02-efs가 plan에서 막음"
  type        = string

  validation {
    condition     = contains(["routable", "internal"], var.placement)
    error_message = "placement(efs_placement)는 routable 또는 internal이어야 합니다."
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

variable "operation" {
  description = "운영 모드인지 (operation_mode = \"enable\"). 운영 모드면 01-network 접근자 목록 중 operation = false인 목록(project_adm, project_dev 등)을 SG 기본 규칙에서 뺌"
  type        = bool
  default     = false
}
