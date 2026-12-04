variable "cluster" {
  description = "04-eks 계약 (/iac/<site>/04-eks/cluster): cluster_name, endpoint, certificate_authority(base64), version, oidc_provider_arn 등"
  type        = any
}

variable "nodes" {
  description = "05-eks-node 계약 (/iac/<site>/05-eks-node/nodes): cluster_name, placement, pod_roles 등"
  type        = any
}

variable "region" {
  description = "클러스터 리전 (aws eks get-token --region)"
  type        = string
}

variable "exec_role_arn" {
  description = <<-EOT
    토큰을 받을 때 assume할 역할 (aws eks get-token --role-arn). null(기본값)이면 Terraform 실행 자격 증명 그대로.
    실행 주체가 클러스터 관리자가 아니고, 관리자로 등록된 역할(04-eks admin_role_arns)을 assume해야 할 때만 씀
  EOT
  type        = string
  default     = null
}
