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

variable "role_labels" {
  description = "코드가 정하는 노드 라벨 (04-eks: 칸에 따라 iac/role = mgmt | svc). 사이트 labels보다 우선"
  type        = map(string)
  default     = {}
}

variable "role_taints" {
  description = "코드가 더하는 taint (05-eks-node: 관리 노드가 따로 있을 때 mgmt 칸에 CriticalAddonsOnly=true:NoSchedule). 같은 key의 사이트 taint는 이 값으로 대체"
  type        = list(object({ key = string, value = optional(string), effect = string }))
  default     = []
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

variable "environment" {
  description = "환경 (dev, stg, prd). CSV 파일 고르기: <이름>.<환경>.csv → 없으면 <이름>.csv. null이면 공통 파일만"
  type        = string
  default     = null
}
