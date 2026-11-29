# s3-core 접근 정책 JSON

버킷마다 `src/<name>.policy.json`으로 접근 정책을 넣습니다 (예: `s3-files.policy.json`). 파일이 없으면 접근 정책 없음 (같은 계정 IAM 권한으로만 접근).
예제: `policy.example.json` (적용되지 않음. 역할별 읽기·쓰기, 관리 역할만 버킷 삭제·정책 변경)

- 형식: `{ "Statement": [ ... ] }` 또는 `[ ... ]`. IAM 정책 문법 그대로. JSON이 잘못되면 plan에서 막습니다
- 코드가 항상 앞에 넣는 문장 (JSON에 넣지 않음): HTTPS만, TLS 1.2 이상, 다른 KMS 키·암호화 방식 거부
- VPC 엔드포인트 전용 차단은 JSON이 아니라 버킷 옵션 `vpce_only`(기본 끔)로 켭니다. 예외 역할을 코드가 자동으로 넣습니다
- 자리표시자 (plan 때 실제 값으로 바뀜)

| 자리표시자 | 값 |
|---|---|
| `{bucket}`, `{bucket_arn}` | 버킷 이름, ARN |
| `{account_id}`, `{region}`, `{partition}` | 이 계정, 리전, 파티션 (aws) |
| `{vpc_id}` | 01-network VPC ID |
| `{vpce_s3}` | 01-network S3 gateway endpoint ID |
| `{kms_key_arn}` | 이 버킷 기본 암호화 키 |
| `{exempt_roles}` | 차단 예외 역할 **JSON 배열** (따옴표 없이 씀): Terraform 실행 역할 + AWS Backup 역할(`<접두어>-role-backup-01`) + 02-s3 `admin_role_arns`. 예 `"aws:PrincipalArn": {exempt_roles}` |

- 거부(Deny) 문장을 직접 쓸 때는 `{exempt_roles}`를 예외로 넣으세요. 빠지면 콘솔 관리자와 AWS Backup도 막힙니다 (AWS Backup은 서비스 주체가 아니라 백업 역할로 S3를 호출)
- 프로젝트 수행자 역할은 Allow 문장에 넣고, 운영 때 그 문장을 지웁니다
- CloudFront 허용 문장은 넣지 않습니다. `cloudfront = true`인 버킷은 CloudFront 단계가 남긴 배포 ARN으로 코드가 자동으로 넣습니다
