# 설계: EC2를 코드 하나(ec2-app) + CSV로

> 상태: **구현함 (2026-12-18), mock 테스트만, 실계정 확인 전**. 설계와 달라진 점은 13장. 브랜치 `tf1.17-aws6_mgkim`
> 이력: 2026-11-24 처음 설계 → ELB 구성·목록 값 때문에 CSV가 복잡해져 보류 → 2026-12-18 사용자와 다시 정함 (이 문서)

## 1. 왜 바꾸나

- 지금은 용도마다 코드 폴더가 따로 있습니다 (`deployment/ec2-was`, `deployment/ec2-webide`, 각 1,522줄, 사실상 같은 코드).
- 용도마다 tfvars 항목을 20개쯤 적습니다. 새 용도는 코드 폴더를 복사해야 합니다.
- WAS·WebIDE는 **예시일 뿐**입니다. 사이트가 쓰는 용도는 사이트마다 다릅니다.

목표:
- 코드는 **`ec2-app` 하나**. 용도 수만큼 반복해서 씁니다.
- 사이트는 **엑셀(시트마다 CSV)**로 서버를 적고 배포합니다. 빈 칸은 기본값.
- 용도 추가 = 행 추가. 코드 폴더를 복사하지 않습니다.

## 2. 결정한 것 (사용자, 2026-12-18)

| # | 항목 | 결정 |
|---|---|---|
| 1 | 코드 | `ec2-was`·`ec2-webide`를 **`ec2-app` 하나로** 합침 |
| 2 | 용도 이름 | 자유 이름, **소문자·숫자만 (하이픈 없음, NAMING.md "이름")**, 길이 제한 (4.1). 예시는 **`frontend`·`backend`** (사이트는 `web`·`was`·`api` 등 원하는 이름) |
| 3 | CSV | **시트 하나 = CSV 하나, 한 줄 = 하나** (서버 한 대, 디스크 하나, 규칙 하나, 정책 하나). 여러 값을 한 칸에 넣지 않음 (엑셀로 작성) |
| 4 | 필수 시트 | **`servers.csv`만 필수**. 나머지는 필요할 때만 |
| 5 | 용도 설정 | `purposes.csv`는 **ALB·자동 확장이 필요한 용도만** 적음. 없는 용도는 기본값 (ALB 없음, 자동 확장 없음) |
| 6 | ALB 허용 대역 | 따로 목록을 두지 않고 **`sg_rules.csv`의 `alb` SG 규칙 줄**로 |
| 7 | WAF | `purposes.csv` `waf_acl_arn` 칸 (용도마다 값 하나) |
| 8 | 추가 IAM 정책 | `policies.csv` (정책 하나 = 한 줄) |
| 9 | 자동 확장(ASG) | **사용 여부로**: `purposes.csv` `autoscale_max`가 비면 만들지 않음, 숫자면 확장 서버 0~N대. 모든 용도에 기본으로 만들지 않음 (최초 이미지·Launch Template 비용) |
| 10 | 입력 방식 | **CSV와 tfvars 둘 다** 받음. **`ec2_input`(기본 `csv`)으로 하나를 고름** |
| 11 | 서브넷 | 용도별 `Use-ec2-<용도>` → 없으면 `Use-ec2` → 둘 다 없으면 plan 에러 (할 일 5번) |
| 12 | 서버 접근·SG | 서버 관리 접근은 **공통 SG(`common`) 규칙**으로 (일반 SSH 또는 접근제어 솔루션, 사이트가 CSV로). 수행사 접근은 **사이트 전체 스위치 `project_access`(기본 false)**. 용도별 접근자 SG 대신 **용도별 연동 SG(`acc`)**: 다른 시스템 연동 IP가 많을 때만 (6장·4.4) |

## 3. 구조

```text
03-compute
 ├ src/                  servers.csv, purposes.csv, volumes.csv, sg_rules.csv, policies.csv
 │                       (+ *.example.csv, README.md: 열 정의·협의 항목)
 ├ main.tf               ec2_input에 따라 CSV 또는 tfvars → 읽기·검사 → ec2-common, ec2-app × 용도
 └ variables.tf          ec2_input, tfvars 입력(ec2_servers 등), 사이트 전체 값

deployment/ec2-common    그대로 (EC2 서브넷, 공통 SG, 주말 중지 태그)
deployment/ec2-app       (새로) ec2-was 기반
   ├ 용도 단위 : SG(서버, ALB는 켰을 때, 연동 acc는 줄이 있을 때), IAM 역할·정책·프로파일, ALB·대상 그룹·리스너·DNS·WAF, 자동 확장
   ├ 서버 단위 : EC2(루트 디스크), Agent 로그 그룹, Agent·마운트 SSM 연결
   └ 디스크 단위: 데이터 볼륨, 연결, 자동 증설 알람

module repo
   _sg_rules_csv         있음 (SG 규칙 해석, 한도 계산)
   CSV 읽기·검사         새로 (servers, purposes, volumes, policies. 리소스 없음, 행 번호 있는 오류)
```

- 같은 용도의 서버는 같은 SG·IAM 역할·ALB를 씁니다 (ALB를 켜면 그 용도 서버가 모두 대상 그룹에 붙음).
- 환경별 파일 규칙은 그대로: `servers.prd.csv`가 있으면 prd에서 그 파일 (`deployment/csv-file`).

## 4. CSV 파일

공통: UTF-8(BOM 허용, 엑셀 "CSV UTF-8"로 저장), 첫 행은 열 이름, **빈 칸 = 기본값**, `memo`는 설명용(Terraform은 무시).

### 한눈에 보기

| 파일 | 필수 | 한 줄 = | 내용 | 파일이 없으면 |
|---|---|---|---|---|
| `servers.csv` | ✅ | 서버 한 대 | 서버 (용도, AMI, 크기, AZ, 백업, 주말 중지). 여기 적은 용도마다 SG·IAM 역할이 만들어짐 | 서버 없음 |
| `purposes.csv` | | 용도 하나 | ALB·자동 확장이 필요한 용도만 (포트, 내부·외부, 도메인, 헬스체크, WAF, 확장 대수) | 모든 용도 ALB·확장 없음 |
| `volumes.csv` | | 디스크 하나 | 데이터 디스크 (크기, 마운트 경로, 자동 증설 상한) | 루트 디스크만 |
| `sg_rules.csv` | | 규칙 하나 | SG 규칙 (공통 `common` = 서버 관리 접근, 서버 `app` = 서비스 포트, 연동 `acc`, ALB `alb` = 허용 대역) | 코드 기본 규칙만 |
| `policies.csv` | | 정책 하나 | 용도 IAM 역할에 더할 정책 | 기본 권한만 (SSM 접속, 로그 전송) |

시트끼리 연결: `servers.csv`의 `purpose`·`no` ← 다른 시트의 `purpose`, `volumes.csv`의 `server_no`. 없는 용도·서버를 적으면 plan에서 막음.

### 4.1 servers.csv — 서버 (필수)

| 열 | 필수 | 기본 | 설명 |
|---|---|---|---|
| `purpose` | ✅ | | 용도 이름. 소문자·숫자만 (하이픈 없음). 그대로 리소스 이름에 들어감: 서버 `<접두어>-ec2-<용도>-01-a`, SG `<접두어>-sg-<용도>-01`, 역할 `<접두어>-role-<용도>-01`, ALB `<접두어>-alb-<용도>-01`. **ALB·대상 그룹 이름 32자 한도**를 넘지 않게 접두어 길이에 따라 길이를 검사 (보통 10자 안팎) |
| `no` | ✅ | | 용도 안 순번 (1부터, 용도 안에서 중복 불가). 이름 `<접두어>-ec2-<용도>-<no 2자리>-<AZ>` |
| `ami` | ✅ | | AMI ID (`ami-…`, 커스텀 이미지). 바뀌어도 서버를 교체하지 않음 |
| `instance_type` | | t3.micro | |
| `az` | | 첫 AZ | AZ 약자 (a, b, c, d). 01-network의 AZ 중 하나 |
| `root_volume_size` | | 30 | 루트 GiB |
| `root_auto_grow_max` | | (끔) | 루트 자동 증설 상한 GiB |
| `backup_plan` | | (없음) | 02-shared 백업 플랜 이름 (예: daily) → 태그 `Backup-<플랜> = true` |
| `key_pair_name` | | (없음) | 미리 만든 key pair. 비우면 Session Manager로만 접속 |
| `weekend_stop` | | false | 주말 중지 대상 |
| `memo` | | | |

```
purpose,no,ami,instance_type,az,root_volume_size,root_auto_grow_max,backup_plan,key_pair_name,weekend_stop,memo
frontend,1,ami-0123456789abcdef0,t3.medium,a,30,,daily,,false,
frontend,2,ami-0123456789abcdef0,t3.medium,c,30,,daily,,false,
backend,1,ami-0fedcba9876543210,m7i.large,a,50,100,daily,,false,
backend,2,ami-0fedcba9876543210,m7i.large,c,50,100,daily,,true,개발 기간만 주말 중지
```

### 4.2 purposes.csv — 용도별 추가 설정 (ALB·자동 확장이 필요한 용도만)

| 열 | 필수 | 기본 | 설명 |
|---|---|---|---|
| `purpose` | ✅ | | servers.csv에 있는 용도 |
| `alb` | | false | ALB 만들기 |
| `alb_internal` | | true | 내부용. 외부용(false)은 01-network `enable_public` 필요 |
| `alb_record_name` | | 용도 이름 | 도메인 `<이름>.<사이트 존>` |
| `app_port` | | 8080 | 서비스 포트 (ALB 대상 포트) |
| `health_check_path` | | `/` | ALB 헬스체크 경로 |
| `waf_acl_arn` | | (없음) | ALB에 붙일 WAF |
| `autoscale_max` | | (끔) | 확장 서버 최대 대수. 비우면 자동 확장을 만들지 않음 |
| `autoscale_ami` | | (최초 이미지) | 확장 서버 이미지. 비우면 이 용도 **첫 서버(no가 가장 작은 서버)**로 최초 이미지를 한 번 만듦 |
| `autoscale_instance_type` | | 첫 서버와 같음 | |
| `scale_out` / `scale_in` | | 80 / 50 | CPU·메모리 그룹 평균(%). 넘으면 +1 / 둘 다 미만이면 -1 |
| `memo` | | | |

```
purpose,alb,alb_internal,alb_record_name,app_port,health_check_path,waf_acl_arn,autoscale_max,autoscale_ami,autoscale_instance_type,scale_out,scale_in,memo
frontend,true,false,www,443,/health,arn:aws:wafv2:ap-northeast-2:111111111111:regional/webacl/web/abc,4,,,,,외부 공개 웹 + 확장 서버 0~4대
```
- backend는 이 시트에 없으므로 ALB·자동 확장 없이 고정 서버만.

### 4.3 volumes.csv — 데이터 디스크

| 열 | 필수 | 기본 | 설명 |
|---|---|---|---|
| `purpose` | ✅ | | |
| `server_no` | ✅ | | servers.csv의 `no` (같은 용도) |
| `no` | ✅ | | 서버 안 디스크 순번 (1부터) |
| `device_name` | ✅ | | 예: `/dev/sdf` |
| `volume_size` | ✅ | | GiB (늘리기만 가능) |
| `volume_type` | | gp3 | |
| `mount_point` | | (마운트 안 함) | 마운트 경로. 시스템 경로 불가 |
| `fs_type` | | xfs | xfs / ext4 |
| `mount_options` | | defaults,nofail | fstab 옵션 |
| `auto_grow_max` | | (끔) | 자동 증설 상한 GiB |
| `memo` | | | |

```
purpose,server_no,no,device_name,volume_size,volume_type,mount_point,fs_type,mount_options,auto_grow_max,memo
backend,1,1,/dev/sdf,100,gp3,/data,xfs,,500,로그·업로드
backend,2,1,/dev/sdf,100,gp3,/data,xfs,,500,
```
- AZ는 서버를 따릅니다. 확장 서버에는 붙지 않습니다 (고정 서버만).

### 4.4 sg_rules.csv — SG 규칙

지금 형식에 `purpose` 열을 앞에 더해 한 파일로 모읍니다 (지금은 용도 폴더마다 파일).

| `sg` 값 | SG 이름 | 언제 만듦 | 넣는 규칙 |
|---|---|---|---|
| `common` (purpose도 `common`) | `<접두어>-sg-ec2common-01` | 항상 (모든 EC2에 붙음) | **(구현: 이 파일이 아니라 `deployment/ec2-common/src/sg_rules.csv`, 13장)** **서버 관리 접근만**: 일반 SSH(`pl:admin` 등) 또는 서버 접근제어 솔루션 IP. 사이트가 정함. `project_access = true`면 수행사 SSH는 코드가 자동 추가 (6장) |
| `app` | `<접두어>-sg-<용도>-01` | 항상 | 그 용도 **서비스 포트** |
| `acc` | `<접두어>-sg-<용도>acc-01` | **그 용도에 `acc` 줄이 있을 때만** | **다른 시스템 연동** (허용 IP가 많을 때 서비스 SG와 나눔 → SG 규칙 한도를 따로 씀). 그 용도 서버에 붙음 |
| `alb` | `<접두어>-sg-<용도>alb-01` | ALB를 켠 용도만 | **ALB 허용 대역** (인바운드) |

`source`: `pl:<prefix list 이름>`, `sg:<용도>.<sg>`(예: `sg:frontend.app`), `cidr:<CIDR>`, `self`. 해석은 지금 공용 모듈(`_sg_rules_csv`) 그대로.

```
purpose,sg,no,direction,protocol,from_port,to_port,source,description,memo
frontend,alb,1,ingress,tcp,443,443,pl:corp,https from corp users,ALB 허용 대역 (있으면 기본 대역 대신)
backend,app,1,ingress,tcp,8080,8080,sg:frontend.app,from frontend,frontend 서버에서만
backend,app,2,egress,tcp,5432,5432,pl:db,to db,DB로
backend,acc,1,ingress,tcp,8443,8443,pl:partner,partner system,연동 시스템 (IP 많음)
```
- 접근제어 솔루션을 쓰는 사이트는 `common` 줄을 `cidr:<접근제어 서버>/32` 하나로 둡니다.
- 코드가 기본으로 넣는 규칙(ALB → 서버, VPC 대역 아웃바운드, gateway endpoint, `project_access` 수행사 SSH)은 적지 않습니다.
- 서버 한 대에 붙는 SG: 공통 + 용도 (기본 2개), 연동 SG는 있을 때만. ALB SG는 ALB에 붙음.
- 지금 코드의 **용도별 접근자 SG**(01-network 접근자 목록으로 SSH 자동 허용, 용도마다 `project_access`)는 없앰 → 관리 접근은 `common`, 수행사는 사이트 스위치, `acc`는 연동 용도로 바뀜.

### 4.5 policies.csv — 추가 IAM 정책

| 열 | 필수 | 설명 |
|---|---|---|
| `purpose` | ✅ | |
| `no` | ✅ | 용도 안 순번 |
| `policy_arn` | ✅ | 정책 ARN |
| `memo` | | |

```
purpose,no,policy_arn,memo
backend,1,arn:aws:iam::111111111111:policy/read-app-bucket,앱 버킷 읽기
```

## 5. 입력 고르기 (`ec2_input`)

```hcl
# 03-compute terraform.tfvars
ec2_input = "csv"      # "csv"(기본) | "tfvars"
```

| 값 | 읽는 것 | 고르지 않은 쪽에 값이 있으면 | 고른 쪽이 비었으면 |
|---|---|---|---|
| `csv` | `src/*.csv` | tfvars EC2 입력은 쓰지 않음 + plan 경고 | `servers.csv` 없음 → plan 막음 |
| `tfvars` | tfvars `ec2_servers`·`ec2_purposes`·`ec2_volumes`·`ec2_sg_rules`·`ec2_policies` | CSV는 쓰지 않음 + plan 경고 | `ec2_servers` 비어 있음 → plan 막음 |

- 스위치는 EC2 입력 전체에 하나 (시트마다 따로 고르지 않음).
- tfvars 형식은 CSV와 같은 칸 이름·키 (`ec2_servers = { "frontend-1" = { purpose = "frontend", no = 1, ami = "…" } }`) → 읽은 뒤 같은 형태로 맞춰서 `ec2-app`에 넘김.
- 다른 단계(둘 다 넣으면 막기)와 방식이 다름. EC2부터 써 보고 다른 단계도 맞출지 나중에 정함.

## 6. 사이트 전체 값 (tfvars, 용도마다 다를 이유가 없는 값)

| 입력 | 기본 | 설명 |
|---|---|---|
| `ec2_input` | csv | 5장 |
| `project_access` | **false** | true면 모든 EC2에 수행사 SSH 허용: 01-network 접근자 목록 `project_adm`·`project_dev`(prefix list) → `ssh_port`, 공통 SG에 코드가 추가. 구축 기간에 켜고 운영 전환 때 끔 (전에는 용도마다 협의 필수값, 2026-12-18 기본 false로) |
| `ssh_port` | 22 | (지금 그대로) |
| `ec2_subnet_access` | ["db", "efs"] | (지금 그대로) EC2 서브넷 Access 태그 |
| `log_retention_days` | 14 | Agent 로그 보관 |
| `enable_cloudwatch_agent` | true | |
| `cloudwatch_agent_schedule` | (없음) | |
| `sg_rule_limit` | 60 | SG 규칙 한도 계산 |
| `auto_grow` | threshold 80, increase_percent 20, min_increase 10 | 자동 증설 기준 (루트·데이터 디스크 공통). 상한만 CSV |

## 7. 자동 확장 (지금 설계 `DESIGN-ec2-asg.md`를 용도 단위로)

- `autoscale_max`가 있는 용도만: 최초 이미지(또는 `autoscale_ami`) → Launch Template → ASG(0~max) → CPU·메모리 스케일링.
- 고정 서버(servers.csv)와 확장 서버가 같은 SG·IAM·ALB 대상 그룹을 씀. 스케일링 지표는 둘을 합친 그룹 평균.
- 최초 이미지는 **용도의 첫 서버**로 한 번만 만듦. 이후 이미지는 Terraform 밖에서 만들어 `autoscale_ami`에 넣음 → 확장 서버만 순차 교체.
- 확장 서버 주말 중지(지금 `autoscale.weekend_stop`)는 1차 범위에서 뺌 (필요하면 `purposes.csv` 칸 추가).

## 8. 서브넷 (할 일 5번)

- 서버: 태그 `Use-ec2-<용도>` 서브넷 → 없으면 `Use-ec2` → 둘 다 없으면 ec2-common 자기 서브넷 (구현, 13장) (eksadm `Use-eksadm` → `Use-ec2`와 같은 방식).
- ALB: 지금처럼 태그 `Use-alb` 서브넷. (용도별 `Use-alb-<용도>`는 필요해지면 추가)
- 01-network `purpose_subnets` `use`에 `ec2-<용도>` 형식 허용 필요.

## 9. 키와 바꿨을 때의 영향

| 데이터 | Terraform 키 | 바꾸면 |
|---|---|---|
| 용도 | `purpose` | 이름 변경 = 그 용도 SG·역할·ALB·서버가 다시 만들어짐 → **바꾸지 않는 값** |
| 서버 | `<purpose>-<no>` | `no` 변경 = 서버 다시 만들어짐 → 바꾸지 않음. 행 순서 변경·중간 삽입은 영향 없음 |
| 디스크 | `<purpose>-<server_no>-<no>` | `device_name` 변경 = 볼륨·데이터 유지, 연결만 다시 |
| SG 규칙 | `<purpose>-<sg>-<no>` | (지금과 같음) 바뀐 줄만 다시 |
| 정책 | `<purpose>-<no>` | 바뀐 줄만 다시 |

CSV는 매번 전체를 읽지만 **내용이 바뀐 행의 리소스만 바뀝니다** (SG 규칙 CSV와 같음).

## 10. 검사 (plan에서 막음, 행 번호 포함)

| 검사 | 예 |
|---|---|
| 필수 칸 없음 / 빈 칸 | `servers.csv 3행: ami가 비어 있음` |
| 순번 형식·중복 | `servers.csv frontend no 2 중복: 3행, 5행` |
| 참조 | `volumes.csv 4행: 서버 backend-3이 servers.csv에 없음` / `purposes.csv 2행: 용도 api가 servers.csv에 없음` |
| 값 형식 | 용도 이름(소문자·숫자, ALB 이름 32자 이내), AMI ID, 숫자, true/false, AZ, 마운트 경로(시스템 경로 금지), 파일시스템, ARN |
| 서브넷 | `backend: Use-ec2-backend·Use-ec2 서브넷이 없음` |
| 입력 | `ec2_input = csv인데 src/servers.csv가 없음` (고르지 않은 쪽 값은 경고) |

## 11. 바꿀 것 (구현 범위)

| repo | 작업 |
|---|---|
| module | CSV 읽기·검사 모듈 (servers, purposes, volumes, policies). sg_rules는 있는 모듈에 `purpose` 열 대응 |
| deploy | `deployment/ec2-app` (ec2-was 기반: 서버·디스크 for_each, ALB 대상 그룹에 여러 대, 자동 확장 용도 단위) / `ec2-was`·`ec2-webide` 삭제 |
| deploy | `03-compute`: `ec2_input`, tfvars 입력, CSV 읽기, 사이트 전체 값, `ec2-app` 호출, 출력·계약 (`/iac/<site>/03-compute/ec2`의 SG 이름표 `<용도>.<sg>`) |
| deploy | `03-compute/src/`: 예시 CSV(`frontend`·`backend`), README(열 정의·협의 항목) |
| deploy | 01-network: `purpose_subnets` use에 `ec2-<용도>` |
| deploy | 테스트: 읽기·검사, 서버 여러 대·용도 추가, ALB 여러 대 대상, 자동 확장, 입력 선택, 서브넷 순서 |
| 이동 | state 주소 `module.ec2_was[0]` → `module.ec2_app["was"]` 등. 지금은 테스트 계정뿐 (운영 배포 없음) → `moved` 블록 없이 다시 배포 |

## 12. 정한 것 (2026-12-18, 처음 남은 결정)

| # | 항목 | 결정 |
|---|---|---|
| 1 | `project_access` | 서버·용도 칸이 아니라 **사이트 전체 스위치, 기본 false** (6장). 용도별 SG는 연동 용도 `acc`로 (4.4) |
| 2 | 확장 서버 주말 중지 | **1차 범위에서 뺌** (지금 코드에 있음, 필요하면 `purposes.csv` 칸 추가) |
| 3 | 용도별 ALB 서브넷 `Use-alb-<용도>` | **지금은 안 함**, 필요해지면 |

남은 결정 없음 → 2026-12-18 구현.

## 13. 구현하면서 달라진 것 (2026-12-18, Claude 판단)

| # | 설계 | 구현 | 이유 |
|---|---|---|---|
| 1 | `common` 규칙을 03-compute `src/sg_rules.csv`에 | **`deployment/ec2-common/src/sg_rules.csv`에 그대로**. 03-compute 파일의 `common` 줄은 plan에서 막고 그 파일을 안내 | 04-eks eksadm(`eksadm-common`)도 같은 파일을 읽음. 옮기면 04-eks가 03-compute 폴더를 읽게 됨 |
| 2 | ALB 예시 `cidr:0.0.0.0/0` | 예시를 `pl:corp`로. CSV는 `0.0.0.0/0` 인바운드를 막으므로(공용 helper), 외부용 ALB는 `alb` 줄이 없을 때의 기본 대역(`0.0.0.0/0`)으로 공개 | 예시대로 쓰면 plan 에러 |
| 3 | (없음) ALB 허용 대역 | 그 용도 `alb` 인바운드 줄이 있으면 **그 줄만**, 없으면 기본(내부용 VPC + 사내망, 외부용 `0.0.0.0/0`) | 협의한 대역만 열 수 있게 |
| 4 | ALB → 서버 아웃바운드 | EC2 서브넷 대역 대신 **용도 app SG 참조** | 옛 코드는 `Use-ec2` 태그 서브넷이면 규칙이 빠졌음 |
| 5 | `Use-ec2-<용도>`·`Use-ec2` 둘 다 없으면 plan 에러 | **ec2-common 자기 서브넷**(v1 ec2 칸 → 내부 대역 고정 칸) 유지 | 지금 동작·테스트와 같음. 자기 서브넷도 없으면 그때 plan 에러 |
| 6 | tfvars 모드에서 `ec2_servers`가 비면 plan 막음 | **허용 (서버 없음)** | CSV 모드의 헤더만 있는 `servers.csv`와 같게 |
| 7 | — | 서버 `az`를 비우면 첫 AZ | 이중화는 서버마다 적음 |

