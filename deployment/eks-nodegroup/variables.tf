variable "common" {
  description = "eks-common contract"
  type        = any
}

variable "cluster" {
  description = "eks-cluster 출력 cluster + ready_cluster_name (노드보다 먼저 깔 addon을 만든 뒤의 이름)"
  type = object({
    ready_name                = string
    version                   = string
    endpoint                  = string
    certificate_authority     = string
    service_ipv4_cidr         = string
    cluster_security_group_id = string
  })
}

variable "node_group" {
  description = "노드그룹 키 (이름 <np>-ng-<키>-01)"
  type        = string
}

variable "config" {
  description = "노드그룹 설정 (04-eks eks_node_groups 항목)"
  type = object({
    slot               = string
    instance_types     = list(string)
    min_size           = number
    desired_size       = number
    max_size           = number
    disk_size          = number
    ami_id             = optional(string)
    architecture       = string
    capacity_type      = string
    labels             = map(string)
    taints             = list(object({ key = string, value = optional(string), effect = string }))
    metadata_hop_limit = number
    max_unavailable    = number
  })
}

variable "ebs_kms_key_arn" {
  description = "노드 디스크 암호화 키 (00-bootstrap ebs 키). null이면 계정 기본 EBS 키"
  type        = string
  default     = null
}

variable "name" {
  description = "stack 이름 (Stack·ResourceKey 태그)"
  type        = string
  default     = "eks-nodegroup"
}

variable "sg_rules_csv" {
  description = "노드그룹 SG 규칙 CSV 내용 (테스트용). null이면 src/<노드그룹>.sg_rules.csv"
  type        = string
  default     = null
}

variable "sg_rule_limit" {
  type    = number
  default = 60
}

variable "common_tags" {
  type    = map(string)
  default = {}
}
