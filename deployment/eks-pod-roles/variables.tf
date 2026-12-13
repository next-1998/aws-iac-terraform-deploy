variable "name" {
  description = "stack 이름 (Stack·ResourceKey 태그)"
  type        = string
  default     = "eks-pod-roles"
}

variable "np" {
  description = "이름 접두어 (01-network base.name_prefix)"
  type        = string
}

variable "site" {
  type = string
}

variable "resource_tags" {
  type    = map(string)
  default = {}
}

variable "cluster_name" {
  description = "EKS 클러스터 이름 (역할 설명, ca 템플릿의 ASG 태그)"
  type        = string
}

variable "pod_roles" {
  description = <<-EOT
    Pod Identity 역할 (키 → 설정). 이름 <np>-role-pod<키>-01, 신뢰 정책 pods.eks.amazonaws.com
      policy_arns : 연결할 관리형 정책 ARN
      template    : 이 폴더 policies/pod-<template>.json.tftpl 인라인 정책 (null이면 없음)
                    fluentbit (Pod·노드 로그 그룹에 쓰기만), ebs-kms (EBS 키로 볼륨 암호화), externaldns (private zone 레코드만)
                    lbc (AWS Load Balancer Controller 공식 정책 v3.7.1, docs/install/iam_policy.json)
                    ca (Cluster Autoscaler: 조회 + 이 클러스터 ASG만 크기 조정)
                    karpenter (Karpenter v1.15.4 공식 정책. 인스턴스 프로필 생성·삭제 권한은 뺌: 미리 만든 프로필 사용)
                    keda (KEDA operator: keda_scalers에서 고른 AWS 지표 읽기만, 이 계정·리전)
  EOT
  type = map(object({
    policy_arns = optional(list(string), [])
    template    = optional(string)
  }))
  default = {}
}

variable "log_group_arns" {
  description = "fluentbit 템플릿: 쓰기를 허용할 로그 그룹 ARN (Pod·노드 로그)"
  type        = list(string)
  default     = []
}

variable "ebs_kms_key_arn" {
  description = "ebs-kms 템플릿: 볼륨 암호화 키 (00-bootstrap ebs 키)"
  type        = string
  default     = null
}

variable "private_zone_id" {
  description = "externaldns 템플릿: 01-network private zone ID"
  type        = string
  default     = null
}

variable "opensearch_arn" {
  description = "fluentbit 템플릿: OpenSearch Serverless 컬렉션 ARN (05-eks-node eks_logs_to_opensearch). null이면 권한 없음"
  type        = string
  default     = null
}

variable "karpenter" {
  description = "karpenter 템플릿: { node_role_arn (노드 역할, PassRole 대상), queue_arn (중단 알림 SQS) }"
  type = object({
    node_role_arn = optional(string)
    queue_arn     = optional(string)
  })
  default = {}
}

variable "common_tags" {
  type    = map(string)
  default = {}
}

variable "keda_scalers" {
  description = "keda 템플릿: 읽을 AWS 지표 (sqs, cloudwatch, dynamodb, kinesis). 이 계정·리전 리소스 읽기만"
  type        = list(string)
  default     = []
}
