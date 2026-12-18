# 03-compute 서버 입력 (CSV)

EC2 서버는 **엑셀 시트 하나 = CSV 파일 하나**로 적습니다. 고객과 협의한 서버 목록을 그대로 옮기는 것이 목적입니다.
코드는 하나(`deployment/ec2-app`)이고, `servers.csv`에 적은 **용도(purpose)마다** 그 코드가 한 번씩 만들어집니다.

| 파일 | 필수 | 내용 |
|---|---|---|
| `servers.csv` | ○ | 서버 한 대 = 한 줄. 여기 적은 용도마다 SG·IAM 역할·로그 그룹이 생김 (헤더만 있으면 서버 없음) |
| `purposes.csv` | | ALB·자동 확장이 필요한 용도만 한 줄씩 |
| `volumes.csv` | | 데이터 디스크 (서버 하나에 여러 개) |
| `sg_rules.csv` | | 용도 SG 규칙 (서비스 포트, 연동, ALB 허용 대역) |
| `policies.csv` | | 용도 IAM 역할에 더할 정책 |
| `*.example.csv` | | 예시. **적용되지 않습니다.** 필요한 행만 위 파일로 옮겨 씁니다 |

- 파일이 없으면 빈 것으로 봅니다 (`servers.csv`만 꼭 있어야 함).
- 환경별 파일: `servers.prd.csv`가 있으면 prd 환경에서는 그 파일을 씁니다 (다른 시트도 같음, `deployment/csv-file`).
- tfvars로 넣으려면 `ec2_input = "tfvars"` + `ec2_servers`·`ec2_purposes`·`ec2_volumes`·`ec2_sg_rules`·`ec2_policies` (칸 이름은 CSV 열과 같음, `terraform.tfvars` 예시). 두 방식을 섞지 않습니다.
- 잘못된 값은 **plan에서 막히고** `servers.csv 3행: ami '...'는 ...`처럼 파일·행과 이유가 표시됩니다 (아무것도 만들지 않음).

## 1. servers.csv

```csv
purpose,no,ami,instance_type,az,root_volume_size,root_auto_grow_max,backup_plan,key_pair_name,weekend_stop,memo
frontend,1,ami-0123456789abcdef0,t3.medium,a,30,,daily,,false,웹 서버 1
backend,1,ami-0fedcba9876543210,m7i.large,a,50,100,daily,,false,업무 서버
```

| 열 | 필수 | 값 | 비우면 |
|---|---|---|---|
| `purpose` | ○ | 용도 이름. 소문자로 시작하는 소문자·숫자 (하이픈 안 됨). `common`은 못 씀. ALB 이름 32자 안에 들어가야 함 | |
| `no` | ○ | 용도 안 서버 순번 1~99 (이름 `-01`, `-02`). **서버의 식별자** → 바꾸면 다른 서버 (교체) | |
| `ami` | ○ | AMI ID (`ami-…`), 이 계정·리전 기준 | |
| `instance_type` | | 예: `t3.medium` | `t3.micro` |
| `az` | | AZ 끝 글자 (`a`, `c` …). 01-network AZ 중 하나 | 첫 번째 AZ (이중화하려면 서버마다 적기) |
| `root_volume_size` | | 루트 디스크 GiB (8~16384) | 30 |
| `root_auto_grow_max` | | 루트 자동 증설 상한 GiB (> 루트 크기). 02-shared `ebs_auto_grow` 필요 | 자동 증설 없음 |
| `backup_plan` | | 02-shared 백업 플랜 이름 (예: `daily`) | 백업 없음 |
| `key_pair_name` | | 담당자가 만든 key pair 이름 | 키 없음 (Session Manager로 접속) |
| `weekend_stop` | | `true`/`false` (Excel `TRUE`·`FALSE`, `yes`·`no`, `1`·`0`도 됨). 02-shared `ec2_weekend_stop`이 켜져 있어야 동작 | false |
| `memo` 등 | | 자유 (한글 가능, Terraform은 읽지 않음). 열을 더 붙여도 됨 | |

이름: 서버 `<접두어>-ec2-<용도>-<NN>-<az>`, 루트 볼륨 `<접두어>-vol-<용도>root-<NN>-<az>`, 역할 `<접두어>-role-<용도>-01`

## 2. purposes.csv (ALB·자동 확장)

```csv
purpose,alb,alb_internal,alb_record_name,app_port,health_check_path,waf_acl_arn,autoscale_max,autoscale_ami,autoscale_instance_type,scale_out,scale_in,memo
frontend,true,true,www,8080,/health,,4,,,,,내부 ALB + 확장 서버 0~4대
```

| 열 | 값 | 비우면 |
|---|---|---|
| `purpose` | servers.csv에 있는 용도 | |
| `alb` | `true`면 ALB `<접두어>-alb-<용도>-01` + 대상 그룹 (그 용도 **모든 서버**가 대상) | ALB 없음 |
| `alb_internal` | `false`면 외부용 (**01-network `enable_public = true` 필요**) | true (내부용) |
| `alb_record_name` | DNS 이름 앞부분 (`www` → `www.<사이트 도메인>`) | 용도 이름 |
| `app_port` | 서버 서비스 포트 (ALB → 서버) | 8080 |
| `health_check_path` | 상태 확인 경로 | `/` |
| `waf_acl_arn` | WAFv2 regional Web ACL ARN | WAF 없음 |
| `autoscale_max` | 확장 서버 최대 대수 (0~100). 고정 서버(servers.csv)에 **더해서** 늘어남 | 자동 확장 없음 |
| `autoscale_ami` | 확장 서버 AMI | 첫 서버로 이미지를 만들어 씀 |
| `autoscale_instance_type` | 확장 서버 사양 | 첫 서버 사양 |
| `scale_out`, `scale_in` | CPU % (0 < scale_in < scale_out < 100) | 80, 50 |

- ALB 서브넷: 태그 `Use-alb` 서브넷 → 없으면 edge(내부용)·public(외부용). AZ 2개 이상 필요.
- 확장 서버는 주말 중지 대상이 아닙니다 (1차 범위).

## 3. volumes.csv (데이터 디스크)

```csv
purpose,server_no,no,device_name,volume_size,volume_type,mount_point,fs_type,mount_options,auto_grow_max,memo
backend,1,1,/dev/sdf,100,gp3,/data,xfs,,500,로그·업로드
```

| 열 | 필수 | 값 | 비우면 |
|---|---|---|---|
| `purpose`, `server_no` | ○ | 붙일 서버 (servers.csv의 용도·no) | |
| `no` | ○ | 서버 안 디스크 순번 1~20 | |
| `device_name` | ○ | `/dev/sdf` 형식 (서버 안에서 겹치면 안 됨) | |
| `volume_size` | ○ | GiB (1~16384). **늘리기만** 됩니다 (서버 교체 없음) | |
| `volume_type` | | gp3, gp2, io1, io2, st1, sc1 | gp3 |
| `mount_point` | | 마운트 경로. 있으면 SSM으로 포맷(처음만)·마운트·fstab. `/`, `/etc`, `/var`, `/tmp`, `/home` 같은 시스템 경로는 안 됨 (하위 경로는 됨, 예: `/var/app`) | 마운트 안 함 |
| `fs_type` | | xfs, ext4 | xfs |
| `mount_options` | | fstab 옵션 | `defaults,nofail` |
| `auto_grow_max` | | 자동 증설 상한 GiB (> volume_size, mount_point 필요) | 자동 증설 없음 |

## 4. sg_rules.csv (용도 SG 규칙)

```csv
purpose,sg,no,direction,protocol,from_port,to_port,source,description,memo
frontend,alb,1,ingress,tcp,443,443,pl:corp,https from corp users,ALB 허용 대역
backend,app,1,ingress,tcp,8080,8080,sg:frontend.app,from frontend,frontend 서버에서만
backend,app,2,egress,tcp,1521,1521,cidr:10.185.10.0/24,to legacy oracle,기존 사내 DB
backend,acc,1,ingress,tcp,8443,8443,pl:partner,partner system,연동 시스템
```

### 규칙을 붙일 수 있는 SG

| `sg` | 실제 SG | 용도 | 붙는 곳 |
|---|---|---|---|
| `app` | `<접두어>-sg-<용도>-01` | 서비스 포트, 서버에서 나가는 경로 | 서버·확장 서버 |
| `acc` | `<접두어>-sg-<용도>acc-01` | 다른 시스템 연동 (IP가 많을 때 따로). **이 파일에 acc 줄이 있을 때만** 생김 | 서버·확장 서버 |
| `alb` | `<접두어>-sg-<용도>alb-01` | ALB로 들어오는 대역. purposes.csv `alb = true`인 용도만 | ALB |

- **서버 관리 접근(SSH 등)은 여기 넣지 않습니다.** `deployment/ec2-common/src/sg_rules.csv`의 공통 SG(`common`)에 넣습니다 (04-eks eksadm도 같은 파일을 씀). 여기 `common` 줄은 plan에서 막힙니다.
- 서버에는 공통 SG + `app` (+ `acc`)가 같이 붙습니다.
- servers.csv에 없는 용도, ALB가 없는 용도의 `alb` 줄은 plan에서 막힙니다.

### 코드에 이미 있는 기본 규칙 (CSV에 넣지 않음)

| SG | 방향 | 내용 |
|---|---|---|
| `app` | 인바운드 | ALB SG → `app_port` (ALB를 켠 경우) |
| `app` | 아웃바운드 | VPC 대역 전체 (VPC endpoint, 내부 LB, DB), S3/DynamoDB gateway endpoint 443 |
| `alb` | 인바운드 | 80/443 ← 기본 대역 (내부용 VPC + 사내망, 외부용 `0.0.0.0/0`). **이 파일에 그 용도 `alb` 인바운드 줄이 있으면 기본 대역 대신 그 줄만** |
| `alb` | 아웃바운드 | `app_port` → 그 용도 `app` SG |

- 사내망·인터넷으로 나가는 경로는 기본에 없습니다. 필요하면 `app,egress` 줄로 추가합니다.

### 열

| 열 | 필수 | 값 |
|---|---|---|
| `purpose` | ○ | 용도 |
| `sg` | ○ | `app` / `acc` / `alb` |
| `no` | ○ | **용도·SG별** 규칙 순번. 용도 + `sg` + `no`가 규칙의 식별자 (아래 "순번") |
| `direction` | ○ | `ingress` / `egress` |
| `protocol` | ○ | `tcp` / `udp` / `icmp` / `all` |
| `from_port`, `to_port` | ○ | 포트. `all`이면 비움. `icmp`는 `-1,-1`. `ssh`라고 쓰면 03-compute `ssh_port` |
| `source` | ○ | 인바운드면 출발지, 아웃바운드면 목적지 (아래 표) |
| `description` | ○ | AWS에 들어가는 설명. **영문, 숫자, 일부 기호만** |
| `memo` 등 | | 자유 |

| `source` | 의미 | 예 |
|---|---|---|
| `pl:<이름>` | 01-network prefix list (**권장**) | `pl:corp` |
| `pl:pl-xxxx` | prefix list ID | `pl:pl-0a1b2c3d` |
| `cidr:<CIDR>` | IP 대역 (`0.0.0.0/0` 인바운드는 안 됨 → 외부용 ALB 기본 대역으로만) | `cidr:10.185.10.0/24` |
| `sg:app`, `sg:acc`, `sg:alb` | 같은 용도의 SG | `sg:alb` |
| `sg:common` | 공통 SG | `sg:common` |
| `sg:<용도>.<sg>` | 다른 용도의 SG (처음 배포에도 한 번에 적용) | `sg:frontend.app` |
| `sg:sg-xxxx` | 우리 코드 밖 SG ID | `sg:sg-0123abcd` |
| `self` | 같은 SG끼리 (세션 복제 등) | `self` |

### 순번(`no`)
- 번호가 같으면 내용(포트, 대상, 설명)을 고쳐도 **그 규칙만 그 자리에서 수정**됩니다 (통신 끊김 없음).
- 번호를 바꾸거나 다른 SG·용도로 옮기면 다른 규칙으로 봅니다 (삭제 + 생성).
- 지운 번호는 다시 쓰지 않고, 새 규칙은 마지막 번호 다음부터 권장.

### plan에서 막히는 경우
- 형식 오류 (sg, direction, protocol, 포트), 해석할 수 없는 source
- 같은 규칙이 두 줄 (표기만 달라도: `TCP`/`tcp`, `22`/`022`), 코드 기본 규칙과 같은 규칙
- SG 규칙 한도 초과 (SG마다 인·아웃 각 60, prefix list는 `max_entries`만큼. 올렸으면 `sg_rule_limit`)
- `0.0.0.0/0` 인바운드, description에 한글

## 5. policies.csv

```csv
purpose,no,policy_arn,memo
backend,1,arn:aws:iam::111111111111:policy/read-app-bucket,앱 버킷 읽기
```

- 용도 역할에 붙일 IAM 정책 ARN. 필수 정책(SSM 접속, CloudWatch Agent)은 항상 붙고 뺄 수 없습니다.

## 6. 서브넷

용도마다 01-network 태그 서브넷을 찾습니다.

1. 태그 `Use-ec2-<용도>` 서브넷 (01-network `purpose_subnets` `use = ["ec2-<용도>"]`)
2. 없으면 `Use-ec2` 서브넷
3. 없으면 ec2-common 자기 서브넷 (v1 ec2 칸 또는 내부 대역 고정 칸)

서버 `az`에 서브넷이 없으면 plan에서 막힙니다.

## 7. 협의할 것

| 항목 | 대상 | 파일 |
|---|---|---|
| 서버 목록 (용도, AMI, 사양, AZ, 디스크) | 서비스 담당 | servers.csv, volumes.csv |
| ALB (내부/외부, 포트, 도메인, WAF), 자동 확장 | 서비스 담당 | purposes.csv |
| 서비스 사용자 대역 → `alb` 인바운드 (ALB 없으면 `app`) | 서비스 담당·보안팀 | sg_rules.csv |
| 서버가 호출하는 대상 (DB, 사내 API, 프록시) → `app` 아웃바운드 | 서비스 담당·보안팀 | sg_rules.csv |
| 연동 시스템 → `acc` | 보안팀 | sg_rules.csv |
| 서버 관리 접근 (SSH, 접근제어 솔루션) | 보안팀 | `deployment/ec2-common/src/sg_rules.csv` |
| 용도별 서브넷 | 네트워크팀 | 01-network `purpose_subnets` |

출발지·목적지는 01-network `prefix_lists`에 먼저 등록하고 `pl:<이름>`으로 참조합니다.

## 8. Excel로 편집할 때
- 저장 형식은 **"CSV UTF-8 (쉼표로 분리)"** (일반 "CSV"는 한글 memo가 깨질 수 있음)
- 포트·순번 칸은 텍스트 서식 권장. BOM, Windows 줄바꿈은 자동 처리

SG CSV 형식 상세: module repo `module/_sg_rules_csv/README.md`, 검사 코드: module repo `module/_ec2_app_csv`
