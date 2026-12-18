# 03-compute

EC2 서버 전체를 하나의 state로 만듭니다. 사이트마다 다른 것은 **서버 목록(CSV)** 이고, 코드는 고치지 않습니다.

| 모듈 | 조합 코드 | 단계 |
|---|---|---|
| `ec2_input` | module repo `module/_ec2_app_csv` | 입력 해석·검사 (CSV 또는 tfvars) |
| `ec2_common` | `deployment/ec2-common` (서브넷, 라우트, 공통 SG, 용도별 SG). EBS 자동 증설·주말 중지 Lambda는 02-shared (`ec2-ops`) | 1차 조합 |
| `ec2_app["<용도>"]` | `deployment/ec2-app` | 2차 조합 (용도마다) |

- 입력: `src/servers.csv`, `purposes.csv`, `volumes.csv`, `sg_rules.csv`, `policies.csv` (**가이드: [src/README.md](src/README.md)**) 또는 tfvars (`ec2_input = "tfvars"`)
- 읽는 것: `/iac/<site>/01-network/*`, `/iac/<site>/02-shared/shared` (인증서, 백업 플랜, EBS 자동 증설 Lambda)
- 출력: `/iac/<site>/03-compute/ec2` (공통 SG, 용도별 SG — 04-eks가 EKS API 접근 허용에 사용)
- 순서: 01-network → 02-shared → **03-compute**
- 서브넷: 용도마다 태그 `Use-ec2-<용도>` 서브넷 → 없으면 `Use-ec2` 서브넷 → 없으면 자기 서브넷(v1 ec2 칸 또는 내부 대역 고정 칸). `ec2_subnet_access`(예: `["db", "efs"]`)로 자기 서브넷에 `Access-<유형>` 태그를 붙이면 DB·EFS SG가 이 대역을 허용 (그 단계를 다시 apply)
- 서버 관리 접근(SSH 등) 규칙은 `deployment/ec2-common/src/sg_rules.csv` (04-eks eksadm도 같이 씀), 수행사 접근은 `project_access`
- 용도를 추가할 때는 `servers.csv`에 줄을 추가합니다 (코드 복사 없음). 설계: [DESIGN-ec2-app.md](DESIGN-ec2-app.md)
