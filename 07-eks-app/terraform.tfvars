############################################################
# 07-eks-app (서비스용 Pod) — 사이트: simple (예시 값. 실제 값으로 바꿔서 사용)
#   보조 배포: 이미 만들어진 이미지를 바로 올릴 때만 (앱 배포의 기본은 CI/CD, 한 앱은 한쪽만)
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

# 레지스트리. null이면 이 계정 ECR + app_repository_prefix (<계정>.dkr.ecr.<리전>.amazonaws.com/svc → 저장소 svc/app/<서비스>/<이름>). 06 관리용 레지스트리를 따르지 않음
image_registry = null
# app_repository_prefix = "svc"   # 기본 svc (관리용 mgmt와 짝)

# 앱 (이름 → 값). 이미지는 레지스트리 아래 app/<서비스>/<이름>:<태그> (반입 방법은 06-eks-pod README 4장)
# 예:
# apps = {
#   order-api = {
#     namespace = "order"
#     image     = "app/order/api:1.4.2"
#     replicas  = 2
#     cpu       = "250m"
#     memory    = "512Mi"
#     port      = 8080
#     ingress   = { host = "order.example.internal" } # path "/", scheme internal (06 LB Controller 필요)
#     env       = { SPRING_PROFILES_ACTIVE = "dev" }
#   }
# }
apps = {}
