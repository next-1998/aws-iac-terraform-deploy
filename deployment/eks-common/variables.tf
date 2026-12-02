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

variable "node_groups" {
  description = "노드그룹 이름 → 칸(slot: mgmt | svc1 | svc2 | svc3). 서브넷을 정할 때만 씀"
  type        = map(string)

  validation {
    condition     = alltrue([for k, s in var.node_groups : contains(["mgmt", "svc1", "svc2", "svc3"], s)])
    error_message = "node_groups의 slot은 mgmt, svc1, svc2, svc3 중 하나여야 합니다."
  }
}

variable "eksadm" {
  description = "03-compute contract의 EKS 관리 서버 { instance_id, role_arn, sg_id }. 없으면 null"
  type        = any
  default     = null
}

variable "log_namespaces" {
  description = "Pod 로그 그룹을 따로 만들 namespace 목록 (나머지는 _others)"
  type        = list(string)
  default     = []
}

variable "pod_logs" {
  description = "Pod·노드 로그 그룹을 만들지 (fluent-bit addon을 켰을 때)"
  type        = bool
  default     = true
}

variable "container_insights" {
  description = "Container Insights 지표 로그 그룹을 만들지 (amazon-cloudwatch-observability addon을 켰을 때)"
  type        = bool
  default     = true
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

variable "opensearch_arn" {
  description = "fluent-bit가 쓸 OpenSearch Serverless 컬렉션 ARN (04-eks eks_logs_to_opensearch). null이면 권한 없음"
  type        = string
  default     = null
}

variable "pod_roles" {
  description = <<-EOT
    Pod Identity 역할 (키 → 설정). 이름 <np>-role-pod<키>-01, 신뢰 정책 pods.eks.amazonaws.com
      policy_arns : 연결할 관리형 정책 ARN
      template    : 이 폴더 policies/pod-<template>.json.tftpl 인라인 정책 (null이면 없음)
                    fluentbit (Pod·노드 로그 그룹에 쓰기만), ebs-kms (EBS 키로 볼륨 암호화), externaldns (private zone 레코드만)
  EOT
  type = map(object({
    policy_arns = optional(list(string), [])
    template    = optional(string)
  }))
  default = {}
}

variable "ebs_kms_key_arn" {
  description = "EBS CMK (00-bootstrap ebs 키). ebs-kms 템플릿에서 씀"
  type        = string
  default     = null
}
