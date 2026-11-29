############################################################
# 03-cache — 사이트: simple (예시 값. 실제 값으로 바꿔서 사용)
#
# [구축 전 협의 항목]  (★ = 처음에 정하면 이후 변경 어려움)
#   항목                     협의 대상            값
#   ★ 캐시 위치 (대역)       고객 네트워크팀      cache_placement: routable(사내망에서 직접 접속) | internal(내부 대역 100.64, VPC 안 서버만). 실제 위치가 다르면 plan에서 막힘
#   ★ 캐시 서브넷            고객 네트워크팀      01-network Use-cache 태그 서브넷(purpose_subnets)이 있으면 그것, 없으면 내부 대역 고정 칸에 자동 생성, 둘 다 없으면 plan에서 막힘
#     엔진·버전              고객 (서비스 담당)   cache.<키>.engine (valkey 기본 | redis), engine_version
#     사양·이중화            고객 (서비스·운영)   cache.<키>.node_type, replicas (비우면 operation_mode = "enable"일 때 1 → 자동 장애 조치 + Multi-AZ)
#     백업                   고객 운영팀          cache.<키>.backup (AWS Backup이 ElastiCache를 지원하지 않아 자체 스냅샷), backup_retention_days
#     유지 관리·스냅샷 시간  고객 운영팀          cache_windows (UTC. 기본 스냅샷 매일 01:00-02:00 KST, 유지 관리 일요일 03:00-04:00 KST)
#     경보                   고객 운영팀          cache_alarms (기본 엔진 CPU 80%, 메모리 80%, 축출 1개 이상. 연결 수는 값을 정할 때만), 알림 받는 곳은 02-shared alarm_emails
#     접근 허용              고객 보안팀          기본: 03-compute ec2_subnet_access에 cache가 있는 서브넷. 그 밖의 접근은 SG 규칙 CSV deployment/cache-core/src/cache-<키>.sg_rules.csv (또는 cache.<키>.allowed_cidrs)
#     수행자 접근 여부       고객 PM·보안팀       <항목>.project_access (필수, true | false). true면 프로젝트 수행자 접근자 목록(project_adm, project_dev)을 이 리소스 접근자 SG에 붙임. 비우면 plan에서 막힘
#     인증                   고객 보안팀          TLS 항상 + AUTH 토큰 = 이름 규칙 조합(<접두어>-cache-<키>-01). 토큰을 tfvars에 넣지 않음
#     암호화 키 (CMK)        고객 보안팀          central_kms_key_arns.cache (조직 중앙 키를 쓸지)
#     삭제 보호              고객 운영팀          operation_mode, deletion_protection.cache (삭제 시 최종 스냅샷), deletion_protection.kms_keys
#
# 배포 순서: 01-network → 02-shared → 03-cache (03-compute와 병렬) → 03-compute 배포 뒤 03-cache 다시 apply (Access-cache 서브넷이 생긴 뒤 접근 허용이 들어감)
############################################################
site        = "simple"
environment = "dev"
region      = "ap-northeast-2"
common_tags = {}

# ── 캐시 위치 ──────────────────────────────────────────────────
# 위치 협의값 (필수). 캐시 서브넷이 이 값과 다른 대역이면 plan에서 막힘
cache_placement = "internal"
# 캐시 서브넷: 이 VPC에서 태그 Use-cache = true (Tier = private) 서브넷이 AZ마다 있으면 그 서브넷 (01-network purpose_subnets 등)
# 없으면 내부 대역 cache 칸(01-network가 계산, AZ당 /26)에 캐시 서브넷을 만듦. 내부 대역도 없으면 plan에서 막힘

# ── 캐시 ──────────────────────────────────────────────────────
# 이름 <접두어>-cache-<키>-01, SG <접두어>-sg-cache<키>-01, 파라미터 그룹 <접두어>-cache-pagrp-<엔진·주버전>-<키>-01
# 암호화 항상 (저장: cache 키, 전송 중: TLS). AUTH 토큰 = 캐시 이름
# 기본은 빈 값({}): 예시를 그대로 두면 캐시가 만들어지므로, 필요한 것만 주석을 풀어 씁니다
cache = {} # 캐시 목록은 src/caches.csv로도 넣을 수 있음 (열: src/README.md, 예제 src/caches.example.csv)
# cache = {
#   session = {
#     engine         = "valkey"          # valkey | redis
#     engine_version = "8.1"             # 비우면 valkey 8.1 / redis 7.1
#     node_type      = "cache.t4g.micro"
#     # replicas     = 1                 # 복제본 수 0~5 (비우면 operation_mode = "enable"일 때 1)
#     backup         = false             # true면 매일 자체 스냅샷
#     project_access = false             # (필수 협의값) 프로젝트 수행자(project_adm, project_dev)가 이 캐시에 접근하는지
#     # backup_retention_days = 7        # 스냅샷 보관 일수 (1~35)
#     # parameters   = [{ name = "maxmemory-policy", value = "allkeys-lru" }]
#     # allowed_cidrs = ["10.10.0.0/16"] # 추가 허용 대역 (기본: 태그 Access-cache 서브넷)
#   }
# }

# 유지 관리·스냅샷 시간 (UTC로 적음. KST = UTC + 9. 둘 다 60분 이상, 겹치면 안 됨)
cache_windows = {
  snapshot    = "16:00-17:00"         # 매일 01:00-02:00 KST (backup = true일 때)
  maintenance = "sat:18:00-sat:19:00" # 일요일 03:00-04:00 KST
}

# 캐시 기본 경보 (노드마다. 알림은 02-shared 알림 토픽, alarm_emails가 없으면 경보만)
cache_alarms = {
  enabled            = true
  engine_cpu_percent = 80 # 엔진 CPU 80% 이상 15분
  memory_percent     = 80 # 메모리 사용률 80% 이상 15분
  evictions          = 1  # 축출이 5분에 1개 이상, 15분 계속
  # connections      = 1000 # 연결 수 (정할 때만)
}

# 캐시 키 관리자 (비우면 계정 root 정책으로만 관리)
kms_key_administrators = []

# 조직 중앙 키 (용도 cache → 키 ARN). 비우면 이 계정에 캐시 키를 만듦
central_kms_key_arns = {}

# ── 운영 모드 (삭제 보호) ─────────────────────────────────────
operation_mode = null
