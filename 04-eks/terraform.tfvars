############################################################
# 04-eks (클러스터) — 사이트: simple (예시 값. 실제 값으로 바꿔서 사용)
#   노드그룹·addon·로그·OpenSearch는 05-eks-node
#
# [구축 전 협의 항목]  (★ = 처음에 정하면 이후 변경 어려움)
#   항목                     협의 대상            값
#   ★ Kubernetes 버전        고객 (서비스·운영)   eks_cluster.kubernetes_version (표준 지원 기간 확인. 올릴 때 한 번에 1단계)
#   ★ Service 대역           고객 네트워크팀      eks_cluster.service_ipv4_cidr (사내망·VPC 대역과 겹치면 안 됨, 바꾸면 클러스터 교체)
#   ★ 컨트롤 플레인 서브넷   고객 네트워크팀      01-network Use-eks-<control_plane_node_group> 태그 서브넷(routable)이 있으면 그것, 없으면 내부 대역 EKS mgmt 칸 (EKS 4칸은 이 단계가 만듦)
#     클러스터 관리자        고객 보안팀          eks_cluster.admin_role_arns (Terraform 실행 역할·EKS 관리 서버는 자동)
#     백업                   고객 운영팀          eks_cluster.backup_plans (AWS Backup: 클러스터 상태 + PV)
#     base addon 버전        고객 (서비스·운영)   eks_cluster.vpc_cni_version, kube_proxy_version, pod_identity_agent_version (비우면 EKS 기본 버전)
#     암호화 키 (CMK)        고객 보안팀          central_kms_key_arns.eks (조직 중앙 키를 쓸지)
#     삭제 보호              고객 운영팀          operation_mode, deletion_protection.eks, deletion_protection.kms_keys
#
# 클러스터 설정은 이 파일(eks_cluster) 또는 src/cluster.csv 중 한 곳 (형식: src/cluster.example.csv, src/README.md)
# 배포 순서: 01-network(EKS endpoint 포함) → 02-shared → 03-compute(eksadm) → 04-eks → 05-eks-node
############################################################
site        = "simple"
environment = "dev"
region      = "ap-northeast-2"
common_tags = {}

# ── 클러스터 ──────────────────────────────────────────────────
# 이름 <접두어>-eks-<key>-01. API는 private만, 접속은 03-compute EKS 관리 서버(eksadm)에서 (kubeconfig는 05-eks-node가 만듦)
# 기본은 null(만들지 않음): 필요하면 주석을 풀어 쓰거나 src/cluster.csv에 한 줄
eks_cluster = null
# eks_cluster = {
#   key                = "main"
#   kubernetes_version = "1.37"
#   service_ipv4_cidr  = "172.20.0.0/16"
#   admin_role_arns    = []          # 콘솔 관리자 역할 ARN
#   backup_plans       = ["daily"]   # 02-shared 백업 플랜
#   # control_plane_node_group = "mgmt" # 컨트롤 플레인 서브넷 태그 Use-eks-<값> (05-eks-node mgmt 노드그룹 이름)
#   # vpc_cni_version = "v1.20.0-eksbuild.1" # base addon 버전 (비우면 EKS 기본 버전)
# }

kms_key_administrators = []
central_kms_key_arns   = {}
operation_mode         = null
