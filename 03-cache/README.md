# 03-cache

캐시 유형 전체(ElastiCache Valkey / Redis)를 만드는 단계입니다 (state 하나). 01-network, 02-shared, 00-bootstrap 값만 읽고, 03-compute·03-database와 같은 번호라 동시에 배포할 수 있습니다.

| 폴더 | 만드는 것 |
|---|---|
| `deployment/cache-common` | 캐시 키(CMK), 캐시 서브넷 판단(태그 `Use-cache`), 태그 서브넷이 없을 때 캐시 자기 서브넷·라우트 테이블, 서브넷 그룹, 접근 대역 조회(태그 `Access-cache`) |
| `deployment/cache-core` | 캐시 하나마다: 복제 그룹, SG, 파라미터 그룹, 로그 그룹, 경보 |

## 설계

| 항목 | 내용 |
|---|---|
| 이름 | 복제 그룹 `<접두어>-cache-<키>-01`, SG `<접두어>-sg-cache<키>-01`, 파라미터 그룹 `<접두어>-cache-pagrp-<vk8·rd7>-<키>-01`, 서브넷 그룹 `<접두어>-cache-sng-main-01`, 자기 서브넷 `<접두어>-sbn-cache-01-<AZ>`, 키 `<접두어>-kms-cache-01` |
| 서브넷 | 1) 태그 `Use-cache = true` + `Tier = private` 서브넷이 AZ마다 하나씩 있으면 그것 (01-network `purpose_subnets`) 2) 일부 AZ에만 있거나 AZ에 여러 개면 plan에서 막음 3) 없으면 내부 대역 cache 칸(AZ당 /26, `100.64.48.128/26` …)에 자기 서브넷 생성 4) 내부 대역도 없으면 plan에서 막음. 자기 서브넷이 있는데 태그 서브넷이 생기면 옮기고 plan에서 경고 |
| 캐시 목록 CSV (선택) | `src/caches.csv`에 캐시마다 한 줄 (열: `src/README.md`, 예제 `src/caches.example.csv`). 자주 정하는 값만(엔진·버전, 노드, 복제본, 백업, `project_access` 필수), 나머지는 tfvars 기본값. tfvars와 같은 키면 plan에서 막힘 |
| 위치 협의값 | `cache_placement` (routable / internal, 필수). 실제 서브넷 대역이 다르면 plan에서 원인과 고치는 방법을 보여 주고 막음 |
| 엔진 | `valkey`(기본, Redis 호환) 또는 `redis`. 클러스터 모드 끔 (원본 1 + 복제본) |
| 이중화 | `replicas` (0~5). 비우면 `operation_mode = "enable"`일 때 1. 복제본이 있으면 자동 장애 조치 + Multi-AZ |
| 접근 | 포트(기본 6379) ← 태그 `Access-cache = true` 서브넷 대역 (03-compute `ec2_subnet_access`에 `cache`) + `allowed_cidrs`. 설계 때 정한 그 밖의 접근은 SG 규칙 CSV `deployment/cache-core/src/cache-<키>.sg_rules.csv` (`sg` 열 = `cache`, EC2·RDS와 같은 형식). **접근자 목록**(01-network `access_lists`: admin, developer, project_adm, project_dev)은 따로 만든 접근자 SG `<접두어>-sg-<리소스>acc-01`로 허용해 함께 붙임 (운영 모드면 project_adm·project_dev 제외) |
| 인증·암호화 | 전송 중 TLS 항상, 저장 데이터 KMS 암호화 항상 (`cache` 키, 중앙 키 지정 가능). **AUTH 토큰 = 이름 규칙 조합(복제 그룹 이름 `<접두어>-cache-<키>-01`)**. tfvars·Git에 비밀값을 두지 않고, 애플리케이션은 같은 규칙으로 토큰을 정함 (state에는 남음) |
| 백업 | AWS Backup이 ElastiCache를 지원하지 않아 **자체 스냅샷**. `backup = true` → 매일 스냅샷, `backup_retention_days`(기본 7일) 보관. 삭제 보호(`deletion_protection.cache` 또는 운영 모드)면 삭제 시 최종 스냅샷 |
| 시간 | `cache_windows` (사이트 공통, UTC, 둘 다 60분 이상). 기본 스냅샷 매일 01:00-02:00 KST, 유지 관리 일요일 03:00-04:00 KST |
| 경보 | `cache_alarms` (노드마다): 엔진 CPU 80%, 메모리 사용률 80%, 축출 1개 이상, 연결 수(값을 정할 때만). 5분 x 3번 연속이면 경보. 알림은 02-shared 알림 토픽 (없으면 경보만). ElastiCache 이벤트도 같은 토픽으로 |
| 로그 | slow-log, engine-log → CloudWatch `/<VPC 이름>/cache/<캐시 이름>/<로그>` (보관 기간, logs 키) |
| 마이너 버전 | 자동 업그레이드 끔 (기본). 올릴 때는 `engine_version`을 바꿔 apply |
| 결과 | Parameter Store `/iac/<site>/03-cache/cache`: 키 → `{ id, primary_endpoint, reader_endpoint, port, engine, sg_id, tls, auth_token_rule, backup }` (토큰 값은 없음) |

## 배포 순서

1. 01-network (태그 `Use-cache` 서브넷을 쓸 때는 `purpose_subnets`의 `use`에 `cache`)
2. 02-shared (알림 토픽을 쓸 때)
3. 03-cache (03-compute와 병렬)
4. 03-compute (`ec2_subnet_access`에 `cache`)
5. **03-cache 다시 apply**: 처음에는 `Access-cache` 서브넷이 없어 접근 허용이 비어 있음 (plan 때 경고). 서브넷이 생긴 뒤 apply하면 허용 규칙이 들어감

## 실행

```bash
terraform init -backend-config=backend.hcl   # backend.hcl.example 참고
terraform plan  -var-file=<사이트>.tfvars
terraform apply -var-file=<사이트>.tfvars
```
