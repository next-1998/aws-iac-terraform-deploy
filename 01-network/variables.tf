############################################################
# 01-network 입력 (설명과 제약 사항은 terraform.tfvars 주석과 deployment/network-base/variables.tf 참고)
############################################################
variable "layout_version" {
  type    = string
  default = "v1"
}

variable "vpc_cidrs" {
  type = list(object({ cidr = string, role = string }))
}

variable "az_count" {
  type    = number
  default = 2
}

variable "enable_public" {
  type    = bool
  default = false
}

variable "nat_per_az" {
  type    = bool
  default = true
}

variable "tgw_id" {
  type    = string
  default = null
}

variable "corp_cidrs" {
  type    = list(string)
  default = []
}

variable "peerings" {
  type = map(object({
    peering_connection_id = string
    cidrs                 = list(string)
  }))
  default = {}
}

variable "prefix_lists" {
  type = map(object({
    max_entries = number
    entries     = map(string)
  }))
  default = {}
}

variable "manual_subnets" {
  type = list(object({
    name    = string
    az      = string
    cidr    = string
    purpose = string
  }))
  default = []
}

variable "subnet_cidrs" {
  description = "서브넷 CIDR 직접 입력 (용도 → { AZ 끝 글자 → CIDR }). null이면 layout_version 배치 규칙으로 계산. 설명: deployment/network-base/variables.tf"
  type        = map(map(string))
  default     = null
}

variable "purpose_subnets" {
  description = "용도 지정 서브넷 (이름 → { cidrs = { AZ 끝 글자 → CIDR }, use = [종류] }). 여러 종류의 리소스가 함께 씀. 설명: deployment/network-base/variables.tf"
  type = map(object({
    cidrs  = map(string)
    use    = list(string)
    access = optional(list(string), [])
  }))
  default = {}
}

variable "interface_endpoints" {
  type    = list(string)
  default = []
}

variable "vpce_reserved_ips" {
  description = "vpce 서브넷에서 interface endpoint 말고 다른 단계가 쓸 IP 수 (AZ마다). 03-opensearch를 쓰면 1"
  type        = number
  default     = 0
}

variable "gateway_endpoints" {
  type    = list(string)
  default = []
}

variable "endpoint_skip_if_exists" {
  type    = bool
  default = true
}

variable "root_domain" {
  type    = string
  default = ""
}

variable "resolver_rule_id" {
  type    = string
  default = null
}

variable "resolver_inbound" {
  description = "Route 53 Resolver inbound endpoint { enabled, allowed_cidrs }. 설명: deployment/network-base/variables.tf"
  type = object({
    enabled       = optional(bool, false)
    allowed_cidrs = optional(list(string), [])
  })
  default  = {}
  nullable = false
}

variable "enable_flow_logs" {
  type    = bool
  default = true
}

variable "access_lists" {
  description = "접근자 목록 (prefix list, 처음에는 항목 0개). 설명은 deployment/network-base/variables.tf"
  type = map(object({
    max_entries = optional(number, 5)
    operation   = optional(bool, true)
  }))
  default = {
    admin       = { max_entries = 5, operation = true }
    developer   = { max_entries = 5, operation = true }
    project_adm = { max_entries = 5, operation = false } # 프로젝트 수행 (운영 때 삭제)
    project_dev = { max_entries = 5, operation = false } # 프로젝트 개발자 (운영 때 삭제)
  }
}
