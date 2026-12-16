variable "network" {
  description = "01-network contract (base, subnets, routing, endpoints, dns)"
  type        = any
}

variable "name" {
  description = "stack 이름 (Stack·ResourceKey 태그)"
  type        = string
  default     = "eks-common"
}

variable "cluster_key" {
  description = "클러스터 키 (이름 <np>-eks-<키>-01)"
  type        = string
}

variable "control_plane_node_group" {
  description = <<-EOT
    컨트롤 플레인 ENI를 둘 서브넷의 노드그룹 이름. 태그 Use-eks-<이 값> = true (Tier = private) 서브넷이 AZ마다 있으면 그 서브넷 (routable 배치),
    없으면 내부 대역 EKS mgmt 칸. 05-eks-node의 mgmt 노드그룹 이름과 맞춤 (기본 mgmt)
  EOT
  type        = string
  default     = "mgmt"
}

variable "eksadm" {
  description = "EKS 관리 서버 { instance_id, role_arn, sg_id } (04-eks가 같은 state에서 만듦, 값은 apply 전까지 모를 수 있음). 없으면 null"
  type        = any
  default     = null
}

variable "log_retention_days" {
  type    = number
  default = 14
}

variable "logs_kms_key_arn" {
  description = "로그 그룹 CMK (00-bootstrap logs 키)"
  type        = string
  default     = null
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

variable "sg_rules_csv" {
  description = "클러스터 SG 규칙 CSV 내용 (테스트용). null이면 src/sg_rules.csv"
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
