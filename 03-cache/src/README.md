# 03-cache 캐시 목록 CSV

캐시마다 자주 정하는 값만 `src/caches.csv`에 한 줄로 넣습니다 (선택). 파일이 없으면 tfvars(`cache`)만 씁니다. 예제: `caches.example.csv` (적용되지 않음)

| 열 | 값 | 비우면 |
|---|---|---|
| `no` | 순번 (1 이상 정수, 중복 불가) | 필수 |
| `name` | 캐시 키 (소문자로 시작, 소문자·숫자 12자 이하). 이름 `<접두어>-cache-<name>-01` | 필수 |
| `engine` | `valkey` 또는 `redis` | `valkey` |
| `engine_version` | 예 `8.1`, `7.1` | valkey 8.1 / redis 7.1 |
| `node_type` | 예 `cache.t4g.micro` | `cache.t4g.micro` |
| `replicas` | 복제본 수 0~5 (1 이상이면 자동 장애 조치 + Multi-AZ) | 운영 모드면 1, 아니면 0 |
| `backup` | `true`면 매일 자체 스냅샷 (AWS Backup 미지원) | `false` |
| `backup_retention_days` | 스냅샷 보관 일수 1~35 | 7 |
| `project_access` | **필수 협의값.** `true`면 프로젝트 수행자 접근자 목록(project_adm, project_dev)을 이 캐시 접근자 SG에 붙임 | 비우면 plan에서 막힘 |
| `memo` | 메모 (Terraform은 쓰지 않음) | |

- 한 캐시는 tfvars나 CSV 한 곳에만 적습니다 (같은 키면 plan에서 막힘).
- 잘못된 행은 줄 번호와 이유를 보여 주고 plan에서 막습니다.
- CSV에 없는 설정(파라미터, 추가 허용 대역, 스냅샷 복원 등)이 필요하면 그 캐시는 tfvars로 적습니다. 접근 규칙은 캐시별 SG CSV `deployment/cache-core/src/cache-<키>.sg_rules.csv`.
