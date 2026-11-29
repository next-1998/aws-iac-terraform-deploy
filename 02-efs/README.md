# 02-efs

EFS 유형 전체를 만드는 단계입니다 (state 하나). 00-bootstrap, 01-network만 읽고, 02-shared와 같은 번호라 동시에 배포할 수 있습니다.

| 폴더 | 만드는 것 |
|---|---|
| `deployment/efs-common` | EFS 키(CMK), 마운트 서브넷 판단(태그 `Use-efs`), 태그 서브넷이 없을 때 EFS 자기 서브넷·라우트 테이블, 접근 대역 조회(태그 `Access-efs`) |
| `deployment/efs-core` | 파일 시스템 하나마다: EFS, AZ별 마운트 대상, SG, 백업 태그, IA 수명 주기 |

## 설계

| 항목 | 내용 |
|---|---|
| 이름 | 파일 시스템 `<접두어>-efs-<키>-01`, SG `<접두어>-sg-efs<키>-01`, 자기 서브넷 `<접두어>-sbn-efs-01-<AZ>`, 키 `<접두어>-kms-efs-01` |
| 마운트 서브넷 | 1) 태그 `Use-efs = true` + `Tier = private` 서브넷이 AZ마다 하나씩 있으면 그것 (01-network `purpose_subnets` 등) 2) 일부 AZ에만 있거나 AZ에 여러 개면 plan에서 막음 3) 없으면 내부 대역 고정 칸(01-network 계산, AZ당 /26)에 자기 서브넷 생성 4) 내부 대역도 없으면 plan에서 막음. 자기 서브넷이 있는데 태그 서브넷이 생기면 태그 서브넷으로 옮기고 plan에서 경고 |
| EFS 목록 CSV (선택) | `src/efs.csv`에 EFS마다 한 줄 (열: `src/README.md`, 예제 `src/efs.example.csv`). 자주 정하는 값만(`ia_days`, `backup`, 성능·처리량 모드, `project_access` 필수), 나머지는 tfvars 기본값. tfvars와 같은 키면 plan에서 막힘 |
| 위치 협의값 | `efs_placement` (routable / internal). 실제 마운트 서브넷 대역이 다르면 plan에서 원인과 고치는 방법을 보여 주고 막음 |
| 접근 | NFS 2049만. 기본 허용 = 태그 `Access-efs = true` 서브넷 대역 (03-compute `ec2_subnet_access`). 설계 때 정한 그 밖의 접근은 SG 규칙 CSV `deployment/efs-core/src/efs-<키>.sg_rules.csv` (`sg` 열 = `efs`, prefix list는 `pl:<이름>`) 또는 `allowed_cidrs`. **접근자 목록**(01-network `access_lists`: admin, developer, project_adm, project_dev)은 따로 만든 접근자 SG `<접두어>-sg-<리소스>acc-01`로 허용해 함께 붙임 (운영 모드면 project_adm·project_dev 제외) |
| 암호화 | 항상 켬 (`efs` 키, 중앙 키 지정 가능) |
| 백업 | `backup = true` → 태그 `Backup-daily = true` (02-shared AWS Backup이 선택). EFS는 시점 복구(pitr) 없음. 02-shared에 daily 플랜이 없으면 경고 |
| 로그 | EFS는 CloudWatch 로그가 없어 로그 그룹을 만들지 않음 (지표만) |
| 결과 | Parameter Store `/iac/<site>/02-efs/efs`: 키 → `{ id, dns_name, sg_id, mount_ips }` |

## 배포 순서

1. 01-network (태그 `Use-efs` 서브넷을 쓸 때는 `purpose_subnets`의 `use`에 `efs`)
2. 02-efs
3. 03-compute (EC2 서브넷에 `Access-efs` 태그)
4. **02-efs 다시 apply**: 처음에는 `Access-efs` 서브넷이 없어 접근 허용이 비어 있음 (plan 때 경고). 서브넷이 생긴 뒤 apply하면 허용 규칙이 들어감

## 실행

```bash
terraform init -backend-config=backend.hcl   # backend.hcl.example 참고
terraform plan  -var-file=<사이트>.tfvars
terraform apply -var-file=<사이트>.tfvars
```
