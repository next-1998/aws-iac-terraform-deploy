variable "common" {
  description = "eks-common contract"
  type        = any
}

variable "name" {
  description = "stack 이름 (Stack·ResourceKey 태그)"
  type        = string
  default     = "eks-cluster"
}

variable "kubernetes_version" {
  type = string
}

variable "service_ipv4_cidr" {
  type = string
}

variable "support_type" {
  type    = string
  default = "STANDARD"
}

variable "endpoint_public_access" {
  type    = bool
  default = false
}

variable "public_access_cidrs" {
  type    = list(string)
  default = []
}

variable "deletion_protection" {
  type    = bool
  default = false
}

variable "cluster_admins" {
  description = "클러스터 관리자로 등록할 IAM 역할 (키 → ARN). AmazonEKSClusterAdminPolicy (클러스터 전체)"
  type        = map(string)
  default     = {}
}

variable "backup_tags" {
  description = "AWS Backup 선택 태그 (Backup-<plan> = true). 02-shared 백업 플랜이 클러스터 상태·PV를 백업"
  type        = map(string)
  default     = {}
}

variable "addons" {
  description = <<-EOT
    노드보다 먼저 설치할 addon (vpc-cni, kube-proxy, eks-pod-identity-agent: 노드가 Ready가 되는 데 필요한 DaemonSet)
      이름 → { version, configuration_values, pod_identity = [{ service_account, role_arn }] }
  EOT
  type = map(object({
    version              = optional(string)
    configuration_values = optional(string)
    pod_identity = optional(list(object({
      service_account = string
      role_arn        = string
    })), [])
  }))
  default = {}
}

variable "common_tags" {
  type    = map(string)
  default = {}
}
