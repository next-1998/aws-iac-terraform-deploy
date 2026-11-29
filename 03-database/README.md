# 03-database

DB 유형 전체를 하나의 state로 만듭니다. 03-compute와 같은 번호라 **서로 의존하지 않고 병렬로 apply할 수 있습니다** (01-network, 02-shared를 읽고 03-compute 값은 읽지 않음).

| 모듈 | 조합 코드 | 만드는 것 |
|---|---|---|
| `rds_common` | `deployment/rds-common` (1차 조합) | DB 서브넷(태그 `Use-db` 서브넷이 없을 때만: v1 db 칸 또는 내부 대역 고정 칸. 규칙은 `deployment/network-base/README.md` "서브넷 배치 규칙"), 라우트(사내망 TGW 응답 경로), DB 서브넷 그룹, RDS 키 |
| `rds_postgres["<DB 키>"]` / `rds_mysql[…]` / `rds_mariadb[…]` | `deployment/rds-postgres`, `rds-mysql`, `rds-mariadb` (엔진 조합: 엔진 고정값·엔진 전용 검사·CSV) | → `deployment/rds-core` (공통 코어): 파라미터 그룹, DB 인스턴스, 복제본, SG, DB 로그 그룹 |
| `aurora_postgres["<DB 키>"]` / `aurora_mysql[…]` | `deployment/aurora-postgres`, `aurora-mysql` (엔진 조합) | → `deployment/aurora-core`: 클러스터, 인스턴스(쓰기 1 + 읽기 N), 파라미터 그룹 2개(클러스터·인스턴스), SG, 로그 그룹, 백업 태그(클러스터), NLB(쓰기 인스턴스 하나만) |

```bash
cp backend.hcl.example backend.hcl   # 값 입력
terraform init -backend-config=backend.hcl
terraform apply
```

- 입력: `/iac/<site>/01-network/{base,subnets,routing,endpoints}`, `/iac/<site>/02-shared/shared` (백업 플랜 목록), `/iac/_account/00-bootstrap/kms` (logs 키)
- 출력: `/iac/<site>/03-database/rds` (용도별 접속 주소, 포트, 비밀 ARN, SG ID. **비밀번호 자체는 없음**)
- RDS는 AZ 2개 이상 필요 (01-network `az_count` ≥ 2, plan에서 검사)

## 설계

| 항목 | 내용 |
|---|---|
| 엔진 | 엔진별 목록 `rds_postgres`, `rds_mysql`, `rds_mariadb`. 쓰는 엔진 목록만 채움. Aurora(`aurora-core`), Oracle·SQL Server는 같은 틀로 추후 |
| 이름 | DB `<접두어>-rds-<엔진 코드>-<DB 키>-01` (pg / my / mdb), 복제본 `…-<DB 키>-ro-01`, 파라미터 그룹 `<접두어>-rds-pagrp-<엔진·주버전>-<DB 키>-01` (pg16 / my80 / mdb1011), 서브넷 그룹 `<접두어>-rds-sng-main-01`. DB 키는 엔진이 달라도 겹치면 안 됨 |
| DB 목록 CSV (선택) | `src/databases.csv`에 DB마다 한 줄 (열: `src/README.md`). 자주 정하는 값만 받고 나머지는 tfvars 기본값. `backup = true` → daily + pitr, `replica = true` → 같은 사양 복제본 하나(나중에 켜도 됨), `nlb_allowed_cidrs`·`nlb_private_ips`(비우면 자동). 사이트 단위 값(`rds_nlb`, `rds_master_passwords`, `operation_mode`)은 tfvars. tfvars와 같은 DB 키면 plan에서 막힘 |
| 읽기 복제본 | `<엔진 목록>.<DB 키>.replicas = { r1 = {}, … }` → `<접두어>-rds-<엔진>-<DB 키>-ro-01`, `-02` (키 이름순). 원본과 같은 SG·파라미터 그룹·RDS 키, 복제본마다 로그 그룹. 원본 자동 백업 필요(plan에서 검사). 출력 `readers`에 읽기 주소 |
| 스냅샷으로 배포 | `<엔진 목록>.<DB 키>.snapshot_identifier` (DB "이미지"). **처음 만들 때만 적용**, 이후 바꿔도 다시 만들지 않음 (바꾸려면 `-replace`). 복원 뒤 비밀번호는 Secrets Manager 관리로 바뀜. 다른 키로 암호화된 스냅샷은 RDS 키로 복사해서 지정 |
| 파라미터 | DBA에게 받은 값만 `deployment/rds-<엔진>/src/rds-<DB 키>.parameters.csv` (`no,name,value,apply_method,memo`). 나머지는 엔진 기본값 |
| 관리자 비밀번호 | **RDS가 Secrets Manager에 만들고 관리** (`manage_master_user_password`). tfvars·state에 비밀번호 없음. 애플리케이션은 `secret_arn`으로 읽음 (폐쇄망이면 01-network에 `secretsmanager` endpoint 필요) |
| 암호화 | 저장소·비밀·Performance Insights 모두 RDS 키 (`alias/<접두어>-kms-rds-01`, 중앙 키면 `central_kms_key_arns.rds`) |
| 위치 | `db_placement` (routable / internal, 필수). 실제 DB 서브넷 대역이 다르면 plan에서 원인과 고치는 방법을 보여 주고 막음. DB 서브넷이 없는 AZ가 있어도 막음 |
| 접근 | DB 포트 ← **태그 `Access-db = true` 서브넷 대역** (03-compute `ec2_subnet_access`, 01-network `purpose_subnets.access`. 03-compute와 병렬이라 SG 대신 대역. 서브넷이 나중에 생기면 03-database를 다시 apply). 추가는 `deployment/rds-<엔진>/src/rds-<DB 키>.sg_rules.csv` (`sg` = `db`). **접근자 목록**(01-network `access_lists`: admin, developer, project_adm, project_dev)은 따로 만든 접근자 SG `<접두어>-sg-<리소스>acc-01`로 허용해 함께 붙임 (운영 모드면 project_adm·project_dev 제외) |
| 이중화 | `operation_mode = "enable"`이면 Multi-AZ (DB별 `multi_az`로 바꿀 수 있음) |
| 백업·유지 관리 시간 | `db_windows` (사이트 공통, UTC). 기본 백업 매일 02:00-02:30 KST, 유지 관리 일요일 03:00-03:30 KST. 비우면 AWS가 DB마다 임의로 정하므로 항상 지정. Aurora는 클러스터 백업 + 인스턴스 유지 관리에 같은 값. 바꾸면 DB를 다시 만들지 않고 적용 |
| 경보 | `db_alarms` (사이트 공통). 인스턴스마다(원본·복제본·Aurora 인스턴스) CPU 80%, 여유 메모리 100MB, 남은 저장 공간 할당 크기의 10%(RDS만), 연결 수(값을 정할 때만). 5분 x 3번 연속이면 경보. 알림은 02-shared 알림 토픽(`alarm_emails`), 없으면 경보만. 이름 `<접두어>-alm-rds<엔진 코드><DB 키>-<지표>-01` |
| 마이너 버전 | 자동 업그레이드 끔 (기본). 올릴 때는 `engine_version`을 바꿔 apply |
| 고정 IP (NLB) | 특수 상황에만 (기본 없음). 사이트에서 `rds_nlb = { mode = "dedicated" }`(개별) 또는 `{ mode = "shared" }`(통합) 하나로 정하고(섞지 않음), 연결할 DB에 `nlb = { allowed_cidrs }`. 리스너 = DB port, 대상은 원본·대기 IP(상태 확인이 활성만 사용). 읽기 복제본은 NLB에 연결하지 않음(용도가 달라 분리, 복제본 SG도 별도). 대상 등록은 `rds_nlb.target_sync`: `"apply"`(기본) = 배포 때 Terraform이 지금 원본(쓰기) IP 하나를 등록, IP가 바뀌면(장애 조치·유지 관리) 다시 apply / `"lambda"`(선택, 고객 요청 시) = rds-common 동기화 Lambda가 1분마다 + 클러스터 장애 조치 때 바로 맞춤(RDS는 원본·대기 IP 모두). 고정 IP는 출력 `nlb.private_ips` |
| 삭제 보호 | `operation_mode` / `deletion_protection.rds`: 삭제 방지 + 삭제 시 최종 스냅샷. 테스트(기본)는 바로 삭제 |
| 로그 | DB 로그를 CloudWatch로 보냄 (보관 기간·logs 키). **로그 그룹 이름은 AWS가 `/aws/rds/instance/<identifier>/<로그>`로 고정** → "로그 그룹은 `/<VPC 이름>/…`" 규칙의 예외. 미리 만들어 두어 보관 기간·암호화를 Terraform이 정함 |
