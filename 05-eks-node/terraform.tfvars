############################################################
# 05-eks-node (노드) — 사이트: simple (예시 값. 실제 값으로 바꿔서 사용)
#   클러스터·base addon은 04-eks (먼저 배포)
#
# [구축 전 협의 항목]  (★ = 처음에 정하면 이후 변경 어려움)
#   항목                     협의 대상            값
#   ★ 노드 서브넷            고객 네트워크팀      노드그룹마다 01-network Use-eks-<노드그룹> 태그 서브넷(routable)이 있으면 그것, 없으면 04-eks 내부 대역 EKS 칸(100.64)
#     노드그룹               고객 (서비스 담당)   eks_node_groups 또는 src/node_groups.csv: 칸(mgmt/svc1~3), 인스턴스 유형, 노드 수(max_size는 서브넷 IP로 검사), 디스크, 라벨·taint
#     관리·서비스 노드 분리  고객 (서비스·운영)   mgmt 칸 + svc 칸 노드그룹이 함께 있으면 자동 분리 (관리 노드 taint, 관리 addon nodeSelector). mgmt만 있으면 같은 노드 공유
#     노드 이미지            고객 보안팀          ami_id (고객 보안 이미지면 최우선) / 비우면 EKS 최적화 AL2023 최신 (새 AMI가 나오면 apply 때 노드 순차 교체)
#     IMDS hop limit         고객 보안팀          metadata_hop_limit (2 기본: Pod가 노드 역할 사용 가능 / 1: Pod Identity·IRSA로만)
#     addon                  고객 (서비스·운영)   src/addons.csv (켜기·끄기·버전), addon 설정은 eks_addon_configs
#     Pod 로그 namespace     고객 (서비스 담당)   eks_log_namespaces (namespace별 로그 그룹. 나머지는 _others)
#     OpenSearch 전송        고객 (서비스·운영)   eks_logs_to_opensearch (기본 false. 켜려면 03-opensearch 먼저), eks_opensearch_namespaces (비우면 모든 Pod)
#
# 노드그룹은 이 파일(eks_node_groups) 또는 src/node_groups.csv (한 노드그룹은 한 곳에만. 형식: src/node_groups.example.csv, src/README.md)
# 배포 순서: 04-eks → 05-eks-node
############################################################
site        = "simple"
environment = "dev"
region      = "ap-northeast-2"
common_tags = {}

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
#     taints         = [{ key = "role", value = "app", effect = "NO_SCHEDULE" }] # 서비스별 전용 노드일 때만
#   }
# }

# ── 로그 ──────────────────────────────────────────────────────
# Pod 로그 그룹 /<VPC>/eks/<클러스터>/pod/<namespace>. 목록에 없는 namespace는 /pod/_others
eks_log_namespaces     = []
eks_log_retention_days = 14

# Pod 로그를 OpenSearch(03-opensearch 컬렉션)에도 보냄 (선택). CloudWatch → S3 보관은 그대로
eks_logs_to_opensearch    = false
eks_opensearch_namespaces = [] # 비우면 모든 Pod 로그. 예: ["app", "batch"]

# ── addon ─────────────────────────────────────────────────────
# 켜기·끄기·버전은 src/addons.csv. 설정 JSON만 여기 (aws eks describe-addon-configuration 스키마)
eks_addon_configs = {}
# eks_addon_configs = {
#   "coredns" = "{\"replicaCount\": 3}"
# }
eks_addon_policy_arns = {}

central_kms_key_arns = {}
operation_mode       = null
