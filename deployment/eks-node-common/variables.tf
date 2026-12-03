variable "network" {
  description = "01-network contract (base, subnets, routing, endpoints, dns)"
  type        = any
}

variable "cluster" {
  description = "04-eks 계약 (/iac/<site>/04-eks/cluster): cluster_name, cluster_key, slot_subnet_ids·cidrs·usable_ips, eksadm 등"
  type        = any
}

variable "name" {
  description = "stack 이름 (Stack·ResourceKey 태그)"
  type        = string
  default     = "eks-node-common"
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
  description = "03-compute contract의 EKS 관리 서버 { instance_id, role_arn, sg_id }. 없으면 null (eks-addons kubeconfig)"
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

variable "common_tags" {
  type    = map(string)
  default = {}
}
