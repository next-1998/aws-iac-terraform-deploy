# 02-s3

업무용 S3 버킷을 만드는 단계입니다 (state 하나). 로그·관리용 버킷은 00-bootstrap이 만듭니다.
00-bootstrap, 01-network만 읽고, 02-shared·02-efs와 같은 번호라 동시에 배포할 수 있습니다.

| 폴더 | 만드는 것 |
|---|---|
| `deployment/s3-core` | 버킷 하나마다: 버킷, 퍼블릭 접근 차단, 소유권(ACL 끔), 버전 관리, 암호화, 수명 주기, 객체 잠금(선택), 접근 로그, 버킷 정책 |

## 설계

| 항목 | 내용 |
|---|---|
| 이름 | `<접두어>-s3-<키>-01` |
| 버킷 목록 | tfvars `buckets` 또는 CSV `src/buckets.csv` (열: `src/README.md`, 예제 `src/buckets.example.csv`). tfvars와 같은 키면 plan에서 막힘 |
| 보안 기본값 (코드가 항상) | 퍼블릭 접근 4개 차단, ACL 끔(BucketOwnerEnforced), 버전 관리, 기본 암호화 = s3 CMK(버킷 키). 정책: HTTPS만, TLS 1.2 미만 거부, 다른 KMS 키·다른 암호화 방식으로 올리기 거부, `aws:kms`만 주고 키 ID를 뺀 올리기 거부(빼면 AWS 관리형 `aws/s3` 키가 쓰임). 암호화 헤더 없이 올리면 기본 암호화(지정 CMK) |
| 접근 정책 | 버킷마다 JSON `deployment/s3-core/src/s3-<키>.policy.json` (IAM 정책 문법, 자리표시자 `{bucket_arn}` `{vpce_s3}` `{account_id}` 등). 네트워크 제한(VPC 엔드포인트만), 역할별 읽기·쓰기, 프로젝트 수행자 역할. 설명·예제 `deployment/s3-core/src/` |
| 암호화 키 | `central_kms_key_arns.s3`가 있으면 중앙 키, 없으면 00-bootstrap s3 키. s3 키 정책이 이 계정 CloudFront 배포의 복호화를 허용 (OAC로 CMK 객체를 읽음. 중앙 키는 같은 허용 필요) |
| 백업 | `backup = true` → 태그 `Backup-daily`, `Backup-pitr` (02-shared AWS Backup이 선택). 02-shared에 플랜이 없으면 경고 |
| 수명 주기 | 이전 버전 `noncurrent_days`(기본 30일) 뒤 삭제, 끝나지 않은 멀티파트 업로드 7일 뒤 정리, `transition_days`·`storage_class`·`expiration_days`(선택) |
| 객체 잠금 | `object_lock = { mode, days }` (선택, **만들 때만 켤 수 있음**). COMPLIANCE는 보관 기간 동안 아무도(루트 포함) 지울 수 없음 |
| 접근 로그 | 00-bootstrap 로그 버킷 `<VPC 이름>/s3/<버킷 이름>/` (날짜별 폴더). 로그 버킷 정책이 이 계정 버킷의 기록만 허용 |
| CloudFront | `cloudfront = true` → 태그 `Use-cloudfront = true` + **OAC** `<접두어>-oac-<키>-01` (S3 원본, 항상 서명. ID는 결과 `oac_id`). 배포는 마지막 CloudFront 단계(이름 미정, 지금은 보류)가 이 OAC로 만듦. CloudFront 단계가 태그로 버킷을 찾아 배포하고 `/iac/<site>/03-cdn/cloudfront`(버킷 키 → 배포 ARN 목록)에 남기면, 02-s3를 다시 apply할 때 그 배포만 읽기 허용 문장이 들어감 |
| 삭제 보호 | `operation_mode` / `deletion_protection.buckets`: 삭제 불가. 테스트(기본)는 객체·버전까지 지우고 삭제 |
| 결과 | Parameter Store `/iac/<site>/02-s3/s3`: 키 → `{ name, arn, cloudfront, oac_id, backup }` |

## 실행

```bash
terraform init -backend-config=backend.hcl   # backend.hcl.example 참고
terraform plan  -var-file=<사이트>.tfvars
terraform apply -var-file=<사이트>.tfvars
```
