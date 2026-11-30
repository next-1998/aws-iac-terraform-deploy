variable "common" {
  description = "eks-common contract"
  type        = any
}

variable "name" {
  description = "stack 이름 (Stack·ResourceKey 태그)"
  type        = string
  default     = "eks-addons"
}

variable "ready_cluster_name" {
  description = "노드그룹을 모두 만든 뒤의 클러스터 이름 (노드가 있어야 ACTIVE가 되는 addon이 이 값을 받음)"
  type        = string
}

variable "cluster" {
  description = "eks-cluster 출력 cluster (kubeconfig, 모니터 대상)"
  type        = any
}

variable "addons" {
  description = <<-EOT
    노드그룹 뒤에 설치할 addon. 이름 → { version, configuration_values, pod_identity = [{ service_account, role_arn }], after = [먼저 있어야 할 addon] }
      after가 있는 addon(예: adot ← cert-manager)은 나머지 addon을 만든 뒤에 만듦
  EOT
  type = map(object({
    version              = optional(string)
    configuration_values = optional(string)
    pod_identity = optional(list(object({
      service_account = string
      role_arn        = string
    })), [])
    after = optional(list(string), [])
    # addon이 Pod Identity 연결 파라미터를 받지 않을 때 (community addon) 따로 만드는 연결
    pod_identity_separate = optional(list(object({
      namespace       = string
      service_account = string
      role_arn        = string
    })), [])
  }))
  default = {}
}

variable "network_flow_monitor" {
  description = "Network Flow Monitor 범위·VPC 모니터를 만들지 (aws-network-flow-monitoring-agent addon을 켰을 때)"
  type        = bool
  default     = false
}

variable "kubeconfig" {
  description = "EKS 관리 서버(eksadm)에 kubeconfig를 만들지 (03-compute eksadm이 있을 때)"
  type        = bool
  default     = true
}

variable "common_tags" {
  type    = map(string)
  default = {}
}
