# ec2-app

EC2 **용도 하나**를 만듭니다. 03-compute가 `servers.csv`의 용도마다 한 번씩 호출합니다 (`module.ec2_app["<용도>"]`).
2026-12-18 `ec2-was`·`ec2-webide`(같은 코드 두 벌)를 합쳤습니다. 새 용도는 코드를 복사하지 않고 CSV에 줄만 추가합니다.

입력 해석·검사는 03-compute가 module repo `module/_ec2_app_csv`로 먼저 하고, 이 모듈은 정리된 값(`servers`, `volumes`, `alb`, `autoscale`, `policy_arns`, `sg_rules`)을 받습니다. 열 정의는 [03-compute/src/README.md](../../03-compute/src/README.md).

```text
01-network ─▶ ec2-common (서브넷, 공통 SG, 용도별 SG) ─contract─▶ ec2-app["frontend"]
                                                     └─contract─▶ ec2-app["backend"] …
```

## 만드는 것

| 파일 | 리소스 |
|---|---|
| `main.tf` | 서브넷 결정 (`Use-ec2-<용도>` → `Use-ec2`/ec2-common 서브넷), IAM 역할·instance profile (필수 정책 SSM·CloudWatch Agent + policies.csv, 로그 그룹 생성·보관 변경 거부), key pair 조회, EC2 서버 (루트 볼륨만, SG = 공통 + app (+ acc)) |
| `volumes.tf` | 데이터 볼륨·연결, 마운트 SSM 연결(`src/mount_volumes.sh`, 서버마다), EBS 자동 증설 알람 (02-shared Lambda) |
| `logs.tf` | CloudWatch Agent 로그 그룹 (용도마다: messages, secure), Agent 설치·설정 SSM 연결 (`src/cwagent_setup.sh`, 서버별 디스크는 `DISK_MAP`) |
| `sg.tf` | 용도 SG 규칙 (SG 자체는 ec2-common이 만듦: 용도끼리 `sg:<용도>.<sg>` 참조해도 순환 없음). 기본 규칙 + 03-compute `src/sg_rules.csv` |
| `alb.tf` | ALB (`Use-alb` → edge/public), 대상 그룹 (모든 서버), listener (인증서 있으면 80 → 443), DNS 레코드, WAF, 접근 로그 |
| `autoscale.tf` | 자동 확장 (첫 서버로 최초 이미지 또는 지정 AMI → launch template → ASG, CPU 알람·정책). 주말 중지 없음 |
| `outputs.tf` | 서버·서브넷·SG·ALB 출력, 검사 (서버 AZ에 서브넷 없음, ALB AZ 2개 미만, 폐쇄망 외부 ALB) |

## 이름 (`<np>` = 사이트 접두어, `<p>` = 용도)

| 리소스 | 이름 |
|---|---|
| 서버 | `<np>-ec2-<p>-<NN>-<az>` |
| 루트·데이터 볼륨 | `<np>-vol-<p>root-<NN>-<az>`, `<np>-vol-<p><dev>-<NN>-<az>` |
| SG | `<np>-sg-<p>-01`, `<np>-sg-<p>acc-01`, `<np>-sg-<p>alb-01` |
| 역할·instance profile | `<np>-role-<p>-01`, `<np>-ipf-<p>-01` |
| ALB·대상 그룹 | `<np>-alb-<p>-01`, `<np>-tg-<p>-01` |
| SSM 연결 | `<np>-ssa-<p>mount-<NN>`, `<np>-ssa-<p>cwagent-01` |

태그 `Stack = ec2-<p>`, ResourceKey `ec2_<p>`, `ec2_<p>_<NN>`, `ec2_<p>_<NN>_data_<dev>`.

## 옛 ec2-was·ec2-webide와 다른 점

- 서버 여러 대 (용도 안 `no`), 서버마다 AZ·사양·디스크
- 접근자 SG(`<용도>acc`의 옛 의미)·ALB 접근 SG 없음 → 수행사 SSH는 사이트 전체 `project_access`(공통 SG), `acc`는 연동용 SG
- ALB 허용 대역은 `sg_rules.csv` `alb` 줄 (없으면 기본 대역), ALB → 서버 아웃바운드는 서브넷 대역 대신 app SG 참조
- 자동 확장 서버 주말 중지 없음
