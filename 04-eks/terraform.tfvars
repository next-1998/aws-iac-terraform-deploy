############################################################
# 04-eks — 사이트: simple (예시 값. 실제 값으로 바꿔서 사용)
#
# [구축 전 협의 항목]  (★ = 처음에 정하면 이후 변경 어려움)
#   항목                     협의 대상            값
#   ★ Kubernetes 버전        고객 (서비스·운영)   eks_cluster.kubernetes_version (표준 지원 기간 확인. 올릴 때 한 번에 1단계)
#   ★ Service 대역           고객 네트워크팀      eks_cluster.service_ipv4_cidr (사내망·VPC 대역과 겹치면 안 됨, 바꾸면 클러스터 교체)
#   ★ 노드 서브넷            고객 네트워크팀      노드그룹마다 01-network Use-eks-<노드그룹> 태그 서브넷(routable)이 있으면 그것, 없으면 내부 대역 EKS 칸(100.64) 자동
#     노드그룹               고객 (서비스 담당)   eks_node_groups: 칸(mgmt/svc1~3), 인스턴스 유형, 노드 수(max_size는 서브넷 IP로 검사), 디스크, 라벨·taint
#     노드 이미지            고객 보안팀          eks_node_groups.<키>.ami_id (고객 보안 이미지면 최우선) / 비우면 EKS 최적화 AL2023 최신 (새 AMI가 나오면 apply 때 노드 순차 교체)
#     IMDS hop limit         고객 보안팀          eks_node_groups.<키>.metadata_hop_limit (2 기본: Pod가 노드 역할 사용 가능 / 1: Pod Identity·IRSA로만)
#     addon                  고객 (서비스·운영)   src/addons.csv (켜기·끄기·버전), addon 설정은 eks_addon_configs
#     Pod 로그 namespace     고객 (서비스 담당)   eks_log_namespaces (namespace별 로그 그룹. 나머지는 _others)
#     OpenSearch 전송        고객 (서비스·운영)   eks_logs_to_opensearch (기본 false. 켜려면 03-opensearch 먼저), eks_opensearch_namespaces (비우면 모든 Pod)
#     클러스터 관리자        고객 보안팀          eks_cluster.admin_role_arns (Terraform 실행 역할·EKS 관리 서버는 자동)
#     백업                   고객 운영팀          eks_cluster.backup_plans (AWS Backup: 클러스터 상태 + PV)
#     암호화 키 (CMK)        고객 보안팀          central_kms_key_arns.eks (조직 중앙 키를 쓸지)
#     삭제 보호              고객 운영팀          operation_mode, deletion_protection.eks, deletion_protection.kms_keys
#
# 배포 순서: 01-network(EKS endpoint 포함) → 02-shared → 03-compute(eksadm) → 04-eks
############################################################
site        = "simple"
environment = "dev"
region      = "ap-northeast-2"
common_tags = {}

# ── 클러스터 ──────────────────────────────────────────────────
# 이름 <접두어>-eks-<key>-01. API는 private만, 접속은 03-compute EKS 관리 서버(eksadm)에서 (kubeconfig 자동)
# 기본은 null(만들지 않음): 필요하면 주석을 풀어 씁니다
eks_cluster = null
# eks_cluster = {
#   key                = "main"
#   kubernetes_version = "1.37"
#   service_ipv4_cidr  = "172.20.0.0/16"
#   admin_role_arns    = []          # 콘솔 관리자 역할 ARN
#   backup_plans       = ["daily"]   # 02-shared 백업 플랜
# }

# ── 노드그룹 ──────────────────────────────────────────────────
# 이름 <접두어>-ng-<키>-01. slot = mgmt(/24) | svc1 | svc2 | svc3(/23). mgmt 칸 노드그룹이 하나 이상 있어야 함
eks_node_groups = {}
# eks_node_groups = {
#   mgmt = {
#     slot           = "mgmt"
#     instance_types = ["t3.large"]
#     min_size       = 2
#     desired_size   = 2
#     max_size       = 3
#   }
#   app = {
#     slot           = "svc1"
#     instance_types = ["m6i.xlarge"]
#     min_size       = 2
#     desired_size   = 2
#     max_size       = 6
#     labels         = { role = "app" }
#     taints         = [{ key = "role", value = "app", effect = "NO_SCHEDULE" }]
#   }
# }

# ── 로그 ──────────────────────────────────────────────────────
# Pod 로그 그룹 /<VPC>/eks/<클러스터>/pod/<namespace>. 목록에 없는 namespace는 /pod/_others
eks_log_namespaces = []

# Pod 로그를 OpenSearch(03-opensearch 컬렉션)에도 보냄 (선택). CloudWatch → S3 보관은 그대로
#   인덱스 <클러스터 이름>-YYYY-MM-DD, 노드 로그는 보내지 않음. 03-opensearch를 먼저 배포해야 함
eks_logs_to_opensearch    = false
eks_opensearch_namespaces = [] # 비우면 모든 Pod 로그. 예: ["app", "batch"]

# ── addon ─────────────────────────────────────────────────────
# 켜기·끄기·버전은 src/addons.csv. 설정 JSON만 여기 (aws eks describe-addon-configuration 스키마)
eks_addon_configs = {}
# eks_addon_configs = {
#   "coredns" = "{\"replicaCount\": 3}"
# }
eks_addon_policy_arns = {}
