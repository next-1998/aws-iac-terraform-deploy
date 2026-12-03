############################################################
# 04-eks 입력 (클러스터). 노드그룹·addon은 05-eks-node
############################################################

variable "kms_key_administrators" {
  description = "EKS 키 관리자 IAM ARN 목록 (비우면 계정 root 정책으로만 관리)"
  type        = list(string)
  default     = []
}

variable "eks_cluster" {
  description = <<-EOT
    EKS 클러스터 (프로젝트당 하나). null이면 만들지 않음. 이름 <접두어>-eks-<key>-01. src/cluster.csv로도 넣을 수 있음 (둘 중 한 곳)
      kubernetes_version     : 필수 협의값. Kubernetes 버전 (예: 1.37). minor를 올리면 업그레이드 (한 번에 1단계, 노드·addon도 따라 올라감)
      service_ipv4_cidr      : 필수 협의값. Service 대역 (사내망·VPC 대역과 겹치면 안 됨. 바꾸면 클러스터 교체)
      support_type           : STANDARD (기본) | EXTENDED (표준 지원 이후 연장, 추가 비용)
      endpoint_public_access : API 공개 (기본 false = private만)
      admin_role_arns        : 클러스터 관리자로 등록할 IAM 역할 (콘솔 관리자 등). Terraform 실행 역할과 EKS 관리 서버(eksadm)는 자동 등록
      backup_plans           : AWS Backup 플랜 (02-shared). 클러스터 상태(Kubernetes 리소스)와 PV를 백업. 예: ["daily"]
      log_retention_days     : 컨트롤 플레인 로그 보관 일수 (S3에는 계정 정책대로 장기 보관)
      control_plane_node_group : 컨트롤 플레인 ENI 서브넷. 태그 Use-eks-<값> 서브넷이 있으면 그 서브넷, 없으면 내부 대역 mgmt 칸 (기본 mgmt, 05-eks-node mgmt 노드그룹 이름과 맞춤)
      vpc_cni_version, kube_proxy_version, pod_identity_agent_version : 노드보다 먼저 까는 addon 버전 (비우면 클러스터 버전의 EKS 기본 버전)
  EOT
  type = object({
    key                        = optional(string, "main")
    kubernetes_version         = string
    service_ipv4_cidr          = string
    support_type               = optional(string, "STANDARD")
    endpoint_public_access     = optional(bool, false)
    public_access_cidrs        = optional(list(string), [])
    admin_role_arns            = optional(list(string), [])
    backup_plans               = optional(list(string), [])
    log_retention_days         = optional(number, 14)
    control_plane_node_group   = optional(string, "mgmt")
    vpc_cni_version            = optional(string)
    kube_proxy_version         = optional(string)
    pod_identity_agent_version = optional(string)
  })
  default = null

  validation {
    condition     = var.eks_cluster == null || can(regex("^[a-z][a-z0-9]{0,9}$", var.eks_cluster.key))
    error_message = "eks_cluster.key는 소문자로 시작하는 소문자·숫자 10자 이하여야 합니다."
  }
  validation {
    condition     = var.eks_cluster == null || can(regex("^1\\.[0-9]{2}$", var.eks_cluster.kubernetes_version))
    error_message = "eks_cluster.kubernetes_version은 1.xx 형식이어야 합니다 (예: 1.37)."
  }
  validation {
    condition     = var.eks_cluster == null || can(regex("^[a-z][a-z0-9]{0,9}$", var.eks_cluster.control_plane_node_group))
    error_message = "eks_cluster.control_plane_node_group은 노드그룹 이름 형식(소문자로 시작, 소문자·숫자 10자 이하)이어야 합니다."
  }
  validation {
    condition = var.eks_cluster == null || alltrue([
      for v in [var.eks_cluster.vpc_cni_version, var.eks_cluster.kube_proxy_version, var.eks_cluster.pod_identity_agent_version] :
      v == null || can(regex("^v[0-9]+\\.[0-9]+\\.[0-9]+-eksbuild\\.[0-9]+$", coalesce(v, "x")))
    ])
    error_message = "eks_cluster의 addon 버전은 vX.Y.Z-eksbuild.N 형식이거나 비워야 합니다."
  }
}
