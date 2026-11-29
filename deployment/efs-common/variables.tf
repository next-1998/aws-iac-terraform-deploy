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

variable "subnet_cidrs" {
  description = "EFS 자기 서브넷 CIDR (AZ 끝 글자 → CIDR). 태그 Use-efs 서브넷이 AZ마다 있으면 쓰지 않음"
  type        = map(string)
  default     = null

  validation {
    condition     = var.subnet_cidrs == null || alltrue([for k, c in coalesce(var.subnet_cidrs, {}) : can(cidrhost(c, 0)) && cidrsubnet(c, 0, 0) == c && tonumber(split("/", c)[1]) >= 16 && tonumber(split("/", c)[1]) <= 28])
    error_message = "subnet_cidrs의 CIDR 형식이 올바르지 않습니다 (네트워크 주소로 시작, /16~/28)."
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
