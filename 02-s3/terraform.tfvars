############################################################
# 02-s3 — 사이트: simple (예시 값. 실제 값으로 바꿔서 사용)
#   업무용 버킷만 만듭니다. 로그·관리용 버킷은 00-bootstrap
#
# [구축 전 협의 항목]  (★ = 처음에 정하면 이후 변경 어려움)
#   항목                     협의 대상            값
#     버킷 목록·용도         고객 (서비스 담당)   buckets (키 → 설정) 또는 src/buckets.csv
#   ★ 객체 잠금              고객 보안·감사팀     buckets.<키>.object_lock (만들 때만 켤 수 있음. COMPLIANCE는 보관 기간 동안 아무도 못 지움)
#     백업                   고객 운영팀          buckets.<키>.backup (AWS Backup daily + pitr)
#     보관·비용              고객 운영팀          noncurrent_days (이전 버전), transition_days·storage_class (저렴한 등급), expiration_days
#     VPC 엔드포인트 전용    고객 보안팀          buckets.<키>.vpce_only (기본 끔), admin_role_arns (콘솔 관리자 역할 예외)
#     접근 정책              고객 보안팀          deployment/s3-core/src/s3-<키>.policy.json (네트워크 제한, 역할별 읽기·쓰기, 프로젝트 수행자 역할)
#     CloudFront 원본        고객 (서비스 담당)   buckets.<키>.cloudfront (태그 Use-cloudfront. CloudFront 단계 배포 뒤 02-s3 다시 apply)
#     암호화 키 (CMK)        고객 보안팀          central_kms_key_arns.s3 (없으면 00-bootstrap s3 키)
#     삭제 보호              고객 운영팀          operation_mode, deletion_protection.buckets
#
#   보안 기본값 (코드가 항상): 퍼블릭 접근 차단, ACL 끔, 버전 관리, s3 CMK 암호화, HTTPS만, TLS 1.2 이상,
#   다른 키·암호화 방식으로 올리기 거부, 끝나지 않은 멀티파트 업로드 7일 뒤 정리, 서버 접근 로그(00-bootstrap 로그 버킷)
############################################################
site        = "simple"
environment = "dev"
region      = "ap-northeast-2"
common_tags = {}

# ── 버킷 ──────────────────────────────────────────────────────
# 이름 <접두어>-s3-<키>-01. 기본은 빈 값({}): 예시를 그대로 두면 버킷이 만들어지므로, 필요한 것만 주석을 풀어 씁니다
# 버킷 목록은 src/buckets.csv로도 넣을 수 있음 (열: src/README.md, 예제 src/buckets.example.csv)
buckets = {}
# buckets = {
#   files = {
#     backup          = true # AWS Backup daily + pitr
#     noncurrent_days = 30   # 이전 버전 보관 일수
#     transition_days = 90   # 90일 뒤 STANDARD_IA로
#     # storage_class   = "STANDARD_IA"
#     # expiration_days = 1095                                # 3년 뒤 삭제
#     # object_lock     = { mode = "GOVERNANCE", days = 30 }  # 만들 때만 켤 수 있음
#     # cloudfront      = false                               # CloudFront 원본 (태그 Use-cloudfront)
#     # access_log      = true                                # 서버 접근 로그
#     # vpce_only       = false                               # VPC 엔드포인트 전용 (기본 끔. 켜면 admin_role_arns를 꼭 넣음)
#   }
# }

# 차단 예외 관리 역할 (vpce_only, 접근 정책 JSON의 {exempt_roles}). Terraform·백업 역할은 자동. 빠진 역할은 콘솔에서도 버킷이 안 보임
admin_role_arns = []

# 조직 중앙 키 (용도 s3 → 키 ARN). 비우면 00-bootstrap s3 키
central_kms_key_arns = {}

# ── 운영 모드 (삭제 보호) ─────────────────────────────────────
operation_mode = null
