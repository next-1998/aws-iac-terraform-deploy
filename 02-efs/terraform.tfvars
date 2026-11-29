############################################################
# 02-efs — 사이트: simple (예시 값. 실제 값으로 바꿔서 사용)
#
# [구축 전 협의 항목]  (★ = 처음에 정하면 이후 변경 어려움)
#   항목                     협의 대상            값
#   ★ EFS 위치 (대역)        고객 네트워크팀      efs_placement: routable(사내망에서 직접 마운트) | internal(내부 대역 100.64, VPC 안 서버만). 실제 위치가 다르면 plan에서 막힘
#   ★ EFS 서브넷             고객 네트워크팀      01-network Use-efs 태그 서브넷(purpose_subnets)이 있으면 그것, 없으면 내부 대역 고정 칸에 자동 생성, 둘 다 없으면 plan에서 막힘
#     파일 시스템 목록·용도  고객 (서비스 담당)   efs (키 → 설정). 서버별·용도별로 나눌지
#     백업                   고객 운영팀          efs.<키>.backup (AWS Backup daily. EFS는 시점 복구 없음)
#     비용 (IA 이동)         고객 (비용)          efs.<키>.ia_days (안 쓰는 파일을 저렴한 등급으로. 기본 30일)
#     접근 허용              고객 보안팀          기본: 03-compute ec2_subnet_access에 efs가 있는 서브넷. 그 밖의 접근은 SG 규칙 CSV deployment/efs-core/src/efs-<키>.sg_rules.csv (또는 efs.<키>.allowed_cidrs)
#     수행자 접근 여부       고객 PM·보안팀       <항목>.project_access (필수, true | false). true면 프로젝트 수행자 접근자 목록(project_adm, project_dev)을 이 리소스 접근자 SG에 붙임. 비우면 plan에서 막힘
#     암호화 키 (CMK)        고객 보안팀          central_kms_key_arns.efs (조직 중앙 키를 쓸지)
#     삭제 보호              고객 운영팀          operation_mode, deletion_protection.kms_keys
#
# 배포 순서: 01-network → 02-efs → 03-compute → 02-efs 다시 apply (03-compute의 Access-efs 서브넷이 생긴 뒤 접근 허용이 들어감)
############################################################
site        = "simple"
environment = "dev"
region      = "ap-northeast-2"
common_tags = {}

# ── EFS 위치 ──────────────────────────────────────────────────
# 위치 협의값 (필수). 마운트 서브넷이 이 값과 다른 대역이면 plan에서 막힘
efs_placement = "internal"
# 마운트 서브넷: 이 VPC에서 태그 Use-efs = true (Tier = private) 서브넷이 AZ마다 있으면 그 서브넷 (01-network purpose_subnets 등)
# 없으면 내부 대역 고정 칸(01-network가 계산, AZ당 /26)에 EFS 서브넷을 만듦. 내부 대역도 없으면 plan에서 막힘

# ── 파일 시스템 ───────────────────────────────────────────────
# 이름 <접두어>-efs-<키>-01, SG <접두어>-sg-efs<키>-01 (NFS 2049만). 암호화 항상 (efs 키)
# 기본은 빈 값({}): 예시를 그대로 두면 EFS가 만들어지므로, 필요한 것만 주석을 풀어 씁니다
efs = {} # EFS 목록은 src/efs.csv로도 넣을 수 있음 (열: src/README.md, 예제 src/efs.example.csv)
# efs = {
#   app = {
#     ia_days = 30   # 이 기간 동안 안 쓴 파일은 IA(저렴한 저장 등급)로 (1, 7, 14, 30, 60, 90, 180, 270, 365). 0이면 끔
#     backup  = true # AWS Backup daily (태그 Backup-daily = true)
#     project_access = false # (필수 협의값) 프로젝트 수행자(project_adm, project_dev)가 이 EFS에 접근하는지
#     # allowed_cidrs    = ["10.10.0.0/16"]  # 추가 허용 대역 (기본: 태그 Access-efs 서브넷)
#     # performance_mode = "generalPurpose"  # generalPurpose | maxIO
#     # throughput_mode  = "elastic"         # elastic | bursting | provisioned
#   }
# }

# EFS 키 관리자 (비우면 계정 root 정책으로만 관리)
kms_key_administrators = []

# 조직 중앙 키 (용도 efs → 키 ARN). 비우면 이 계정에 EFS 키를 만듦
central_kms_key_arns = {}

# ── 운영 모드 (삭제 보호) ─────────────────────────────────────
operation_mode = null
