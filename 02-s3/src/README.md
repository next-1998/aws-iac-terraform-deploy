# 02-s3 버킷 목록 CSV

버킷마다 자주 정하는 값만 `src/buckets.csv`에 한 줄로 넣습니다 (선택). 파일이 없으면 tfvars(`buckets`)만 씁니다. 예제: `buckets.example.csv` (적용되지 않음)

| 열 | 값 | 비우면 |
|---|---|---|
| `no` | 순번 (1 이상 정수, 중복 불가) | 필수 |
| `name` | 버킷 키 (소문자로 시작, 소문자·숫자 12자 이하). 이름 `<접두어>-s3-<name>-01` | 필수 |
| `backup` | `true`면 AWS Backup daily + pitr (태그 `Backup-daily`, `Backup-pitr`) | `false` |
| `noncurrent_days` | 이전 버전 보관 일수 | 30 |
| `transition_days`, `storage_class` | 이 일수가 지난 객체를 이 등급으로 이동 (STANDARD_IA, INTELLIGENT_TIERING, GLACIER_IR, GLACIER, DEEP_ARCHIVE) | 이동 안 함 / STANDARD_IA |
| `expiration_days` | 이 일수가 지난 객체 삭제 | 삭제 안 함 |
| `object_lock_mode`, `object_lock_days` | 객체 잠금 (GOVERNANCE 또는 COMPLIANCE, 기본 보관 일수). **만들 때만 켤 수 있음** | 안 씀 |
| `cloudfront` | `true`면 CloudFront 원본 (태그 `Use-cloudfront`) | `false` |
| `access_log` | 서버 접근 로그 (00-bootstrap 로그 버킷 `<VPC>/s3/<버킷>/`) | `true` |
| `vpce_only` | `true`면 VPC 엔드포인트 전용 (예외: Terraform·백업 역할, tfvars `admin_role_arns`, AWS 서비스) | `false` |
| `memo` | 메모 (Terraform은 쓰지 않음) | |

- 한 버킷은 tfvars나 CSV 한 곳에만 적습니다 (같은 키면 plan에서 막힘). 잘못된 행은 줄 번호와 이유를 보여 주고 plan에서 막습니다
- 접근 정책은 버킷별 JSON `deployment/s3-core/src/s3-<키>.policy.json` (설명 `deployment/s3-core/src/README.md`)
