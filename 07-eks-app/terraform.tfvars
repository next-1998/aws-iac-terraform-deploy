############################################################
# 07-eks-app (서비스용 Pod) — 사이트: simple (예시 값. 실제 값으로 바꿔서 사용)
#   지금은 EKS 접속 골격만. 앱 자리는 README "정할 것" 결정 뒤 추가 (앱 배포는 CI/CD)
#
# 실행 위치: EKS API가 private 전용이라 VPC 안(eksadm)에서 실행 (README "실행 위치")
# 배포 순서: 04-eks → 05-eks-node → (06-eks-pod) → 07-eks-app
############################################################
site        = "simple"
environment = "dev"
region      = "ap-northeast-2"
common_tags = {}

# true면 04-eks·05-eks-node 계약을 읽고 클러스터 접속을 확인 (plan 때 API 서버 버전 조회)
eks_app_enabled = false

# 토큰용 assume 역할. 실행 주체가 클러스터 관리자가 아닐 때만 (eksadm에서 실행하면 비워 둠)
eks_exec_role_arn = null
