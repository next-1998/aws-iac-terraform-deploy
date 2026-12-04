############################################################
# 07-eks-app 입력 (서비스용 Pod). 지금은 EKS 접속 골격만 (앱 자리는 README "정할 것" 결정 뒤 추가)
############################################################

variable "eks_app_enabled" {
  description = "이 단계를 켬. true면 04-eks·05-eks-node 계약을 읽고 클러스터 접속을 확인함 (plan 때 API 서버 버전 조회)"
  type        = bool
  default     = false
}

variable "eks_exec_role_arn" {
  description = <<-EOT
    Kubernetes 토큰을 받을 때 assume할 역할 (aws eks get-token --role-arn). null(기본값)이면 Terraform 실행 자격 증명 그대로.
    실행 주체가 클러스터 관리자로 등록되지 않았을 때만 씀 (eksadm에서 실행하면 필요 없음: eksadm 역할은 04-eks가 관리자로 등록)
  EOT
  type        = string
  default     = null
}
