############################################################
# 03-opensearch — 사이트: simple (예시 값. 실제 값으로 바꿔서 사용)
#
# 로그 검색용 OpenSearch Serverless (선택 기능). 쓰지 않으면 opensearch = null (기본) 그대로 두거나 이 단계를 배포하지 않음
#
# [구축 전 협의 항목]  (★ = 처음에 정하면 이후 변경 어려움)
#   항목                     협의 대상            값
#   사용 여부                고객 (서비스·운영)   opensearch (null = 안 씀). 쓰면 04-eks eks_logs_to_opensearch = true
#   보관 기간                고객 운영팀          opensearch.retention_days (기본 14일. 오래된 로그는 S3)
#   가용성                   고객 운영팀          opensearch.standby_replicas (비우면 운영 모드에서 켬. 켜면 비용 약 2배)
#   관리자                   고객 운영팀          opensearch.admin_role_arns (Dashboards·관리. Terraform 실행 역할은 자동)
#   ★ 암호화 키 (CMK)        고객 보안팀          central_kms_key_arns.opensearch (조직 중앙 키를 쓸지). 컬렉션을 만든 뒤 바꿀 수 없음
#
# 배포 순서: 01-network → 03-opensearch (03-compute·03-database·03-cache와 병렬) → 04-eks (eks_logs_to_opensearch = true)
# 접근: VPC 안에서만 (01-network VPC endpoint 서브넷·공용 SG). 권한은 IAM + data access 정책
############################################################
site        = "simple"
environment = "dev"
region      = "ap-northeast-2"
common_tags = {}

# ── OpenSearch Serverless ────────────────────────────────────
# 컬렉션 <접두어>-os-<키>-01 (time series), 키 <접두어>-kms-opensearch-01, VPC endpoint <접두어>-vpce-aoss-01
opensearch = null
# opensearch = {
#   key              = "log"   # 소문자·숫자 6자 이하
#   retention_days   = 14      # 인덱스 보관 일수
#   # standby_replicas = true  # 비우면 operation_mode = "enable"일 때 켬
#   admin_role_arns  = []      # 예: ["arn:aws:iam::<계정>:role/<관리자 역할>"]
# }

# OpenSearch 키 관리자 (비우면 계정 root 정책으로만 관리)
kms_key_administrators = []

# 조직 중앙 키 (용도 opensearch → 키 ARN). 비우면 이 계정에 OpenSearch 키를 만듦
central_kms_key_arns = {}

# ── 운영 모드 (삭제 보호) ─────────────────────────────────────
operation_mode = null
