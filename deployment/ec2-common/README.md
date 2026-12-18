# ec2-common

`03-compute` 단계에서 EC2 용도(`ec2-app`, 용도마다 한 번)가 **같이 쓰는 리소스**를 만듭니다.

```text
01-network (Parameter Store) ──network──▶ ec2-common ──contract──▶ ec2-app["<용도>"] (용도마다)
```

## 만드는 것

| 파일 | 리소스 |
|---|---|
| `subnet.tf` | EC2 서브넷(태그 `Use-ec2` 서브넷이 없을 때만: v1 ec2 칸 또는 내부 대역 고정 칸 `100.64.56.0/22`의 AZ별 /24, + `purpose = "ec2"` 수동 서브넷), AZ별 라우트 테이블, gateway endpoint(S3 등) 연결. 태그 `Access-<유형>`(`subnet_access`)을 붙여 DB·EFS가 이 대역을 허용. 규칙은 `deployment/network-base/README.md` "서브넷 배치 규칙" |
| `sg.tf` | **공통 SG** (서버 접근용). 규칙은 `src/sg_rules.csv` |

라우팅: 0.0.0.0/0 → 같은 AZ의 public NAT(01-network에서 public을 켰을 때), 사내망 → TGW, peering 대역 → peering

## 공통 SG

- SSH, 서버 접근제어처럼 **서버에 들어가는 경로만** 둡니다. 서비스 포트는 각 용도의 개별 SG에 둡니다.
- SG는 **규칙 없이** 만들고, 규칙은 **`src/sg_rules.csv`**에 넣습니다 (`sg` 열: `common`).
- 출발지는 IP보다 **prefix list 이름**(`pl:access_ctl`)을 권장합니다. 01-network에서 만든 이름을 씁니다.
- 형식과 검사 규칙: module repo `module/_sg_rules_csv/README.md`
- 포트 칸에 `ssh`라고 쓰면 03-compute `ssh_port` 값이 들어갑니다 (EC2 용도별 CSV도 같음)

## SSH 포트

- 03-compute `ssh_port` (사이트 전체 하나, 기본 22). 22가 아니면 `src/ssh_port.sh`를 user_data 앞에 붙여 **처음 만들 때만** sshd 포트를 바꿉니다 (drop-in 또는 sshd_config, SELinux 허용, Ubuntu ssh.socket)
- 이후 변경은 서버에서 직접 합니다. 고정 서버는 Terraform이 user_data 변경을 적용하지 않고, 자동 확장 서버는 launch template이 바뀌어 순차 교체됩니다

## 수행사 접근 (project_access)

- 03-compute `project_access = true`면 01-network 접근자 목록 project_adm·project_dev를 공통 SG에 SSH 포트로 허용 (사이트 전체, 운영 모드면 빠짐)

## 용도별 SG

- 03-compute가 서버 입력에서 정한 용도마다 `<접두어>-sg-<용도>-01`(app), `<용도>acc-01`(acc, CSV에 acc 줄이 있을 때), `<용도>alb-01`(ALB를 켠 용도)을 **규칙 없이** 만듦. 규칙은 `deployment/ec2-app`이 넣음 (먼저 만들어 두어 용도끼리 `sg:<용도>.<sg>` 참조해도 순환 없음)

## CSV

- 예제: `src/sg_rules.example.csv` (적용되지 않음. 필요한 행만 `sg_rules.csv`로 옮겨 씀)
- **가이드: [src/README.md](src/README.md)** (규칙을 붙일 수 있는 SG, CSV 형식, 협의 항목)

```csv
sg,no,direction,protocol,from_port,to_port,source,description,memo
common,1,ingress,tcp,22,22,pl:access_ctl,server access control,서버 접근제어 솔루션
```

## 출력: `contract`

| 키 | 내용 |
|---|---|
| `network` | 01-network contract (그대로 전달) |
| `subnet_ids`, `manual_subnets`, `subnet_cidrs`, `route_table_ids` | EC2 네트워크 |
| `common_sg_id` | 공통 SG |
| `purpose_sg_ids` | 용도별 SG (`<용도>.app`, `<용도>.acc`, `<용도>.alb`). 03-compute `purpose_sgs`로 정함 |
| `access_lists`, `project_access` | 접근자 목록 (운영 모드면 수행사 목록 뺌), 수행사 SSH 여부 |

**주의:** `ec2-app`이 남아 있는 상태에서 이 stack을 지우지 마세요. 서브넷과 공통 SG를 모든 EC2가 같이 씁니다.

EBS 자동 증설·주말 중지 Lambda는 02-shared `deployment/ec2-ops`로 옮김 (2026-12-04). 여기서는 02-shared 계약 값(`ebs_grow`)을 받아 contract로 넘김.

