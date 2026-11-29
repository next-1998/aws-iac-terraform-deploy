# 02-efs EFS 목록 CSV

파일 시스템마다 자주 정하는 값만 `src/efs.csv`에 한 줄로 넣습니다 (선택). 파일이 없으면 tfvars(`efs`)만 씁니다. 예제: `efs.example.csv` (적용되지 않음)

| 열 | 값 | 비우면 |
|---|---|---|
| `no` | 순번 (1 이상 정수, 중복 불가) | 필수 |
| `name` | EFS 키 (소문자로 시작, 소문자·숫자 12자 이하). 이름 `<접두어>-efs-<name>-01` | 필수 |
| `ia_days` | 이 기간 안 쓴 파일은 IA로 (0 = 끔, 1, 7, 14, 30, 60, 90, 180, 270, 365) | 30 |
| `backup` | `true`면 AWS Backup daily (태그 `Backup-daily`) | `true` |
| `performance_mode` | `generalPurpose` 또는 `maxIO` | `generalPurpose` |
| `throughput_mode` | `elastic` 또는 `bursting` (provisioned는 tfvars로) | `elastic` |
| `project_access` | **필수 협의값.** `true`면 프로젝트 수행자 접근자 목록(project_adm, project_dev)을 이 EFS 접근자 SG에 붙임 | 비우면 plan에서 막힘 |
| `memo` | 메모 (Terraform은 쓰지 않음) | |

- 한 EFS는 tfvars나 CSV 한 곳에만 적습니다 (같은 키면 plan에서 막힘).
- 잘못된 행은 줄 번호와 이유를 보여 주고 plan에서 막습니다.
- 추가 허용 대역은 tfvars `allowed_cidrs` 또는 EFS별 SG CSV `deployment/efs-core/src/efs-<키>.sg_rules.csv`.
