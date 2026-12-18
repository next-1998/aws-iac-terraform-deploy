# network-base

`01-network` 단계에서 쓰는 조합 코드입니다. **모든 리소스가 공유하는 네트워크만** 만들고, 리소스별 서브넷은 CIDR만 계산해서 넘깁니다.

## 만드는 것

| 리소스 | 조건 |
|---|---|
| VPC (DNS support/hostnames 켬), 기본 SG 잠금(규칙 없음) | 항상 |
| 공통 서브넷: **edge**(내부용 LB), **vpce**(endpoint), **transit**(TGW, private NAT) | 항상 |
| **public** 서브넷 + IGW + public NAT(EIP 삭제 보호) | `enable_public = true` |
| private NAT | internal 대역(100.64)을 쓰고 TGW나 peering이 있을 때 |
| 기존 TGW attachment, 사내망·peering 라우트 | `tgw_id`, `peerings` |
| VPC endpoint (인터페이스·gateway, 다른 state가 만든 것은 skip) | `interface_endpoints`, `gateway_endpoints` |
| private 존(항상), public 존(public일 때) | `root_domain` |
| prefix list | `prefix_lists` (필요한 것만) |
| VPC Flow Logs (S3, Parquet) | `enable_flow_logs` (기본 켬) |

ec2, db, efs, eks 등 리소스별 서브넷은 **만들지 않습니다.** CIDR만 계산해서 contract로 넘기고, 각 `<유형>-common`이 만듭니다. ALB/NLB도 여기서 만들지 않습니다.
여러 종류가 함께 쓰는 **용도 지정 서브넷**(`purpose_subnets`)만 여기서 만들고 태그를 붙입니다 (아래 "서브넷 배치 규칙").

## 서브넷 배치 규칙 (모든 리소스 공통)

리소스(EC2, DB, EFS, 캐시, 이후 EKS)는 plan 때 아래 순서로 서브넷을 정합니다. 예외 없이 이 규칙만 따르므로, 코드나 태그를 바꾸면 다음 apply에서 그대로 반영됩니다.

| 순서 | 조건 | 결과 |
|---|---|---|
| 1 | 태그 `Use-<유형> = true` + `Tier = private` 서브넷이 **모든 AZ에 하나씩** 있음 | 그 서브넷을 씀 (자기 서브넷을 만들지 않음) |
| 2 | 태그 서브넷이 일부 AZ에만 있거나 한 AZ에 여러 개 | **plan 에러** |
| 3 | 태그 서브넷이 없음 | 자기 서브넷 생성: EC2·DB는 배치 규칙 v1 칸(`subnet_cidrs`를 직접 넣지 않았을 때) → 없으면 **내부 대역 고정 칸**. EFS·캐시는 내부 대역 고정 칸 |
| 4 | 3의 칸도 없음 (내부 대역 없음) | **plan 에러** (태그 서브넷을 만들거나 `vpc_cidrs`에 internal 추가) |

- 이미 만든 자기 서브넷이 있는데 태그 서브넷이 생기면, 리소스가 태그 서브넷으로 옮겨지고 자기 서브넷은 삭제됩니다. **plan에 경고**가 나오므로 의도한 변경인지 확인하세요.
- 위치 협의값 `db_placement`, `efs_placement` (`routable` / `internal`)는 필수입니다. 실제 서브넷 대역이 다르면 plan에서 원인과 고치는 방법을 보여 주고 막습니다.
- 태그는 01-network가 붙입니다. Terraform이 관리하는 서브넷에 콘솔에서 태그를 직접 달면 다음 apply 때 지워집니다.

### 서브넷 태그

| 태그 | 붙이는 곳 | 뜻 |
|---|---|---|
| `Tier = public / private` | 모든 서브넷 | 인터넷 경로 유무 |
| `Use-<유형> = true` | 01-network `purpose_subnets.<이름>.use` (`ec2, ec2-<용도>, db, efs, cache, alb, nlb, eksadm, ekscp, rslvin, eks-<노드그룹>`) | 그 유형의 리소스가 이 서브넷에 생김. `ec2-<용도>`(예: `ec2-frontend`)는 03-compute 그 용도 서버만 (없으면 `Use-ec2`) |
| `Access-<유형> = true` | `purpose_subnets.<이름>.access` (`db, efs, cache`), 03-compute `ec2_subnet_access` | 그 유형의 리소스 SG가 이 서브넷 대역을 허용 (나중에 생기면 그 리소스 단계를 다시 apply) |

## 내부 대역 배치 (100.64.0.0/16)

VPC 안에서만 쓰는 리소스용입니다. `vpc_cidrs`에 `internal`을 넣으면 VPC에 붙고, `cidrsubnet`으로 **위치를 고정**합니다 (비율 = 추가 비트, 위치 = 칸 번호. 정한 값은 바꾸지 않음). 서브넷은 지금처럼 각 리소스 단계가 만듭니다.

| 칸 | 대역 | 쓰임 |
|---|---|---|
| 1/4 | `100.64.0.0/18` | AZ 1~4번째 (리전 AZ 이름순) |
| 2/4 | `100.64.64.0/18` | AZ 5번째부터 (1/4과 같은 배치) |
| 3/4, 4/4 | `100.64.128.0/17` | 예비 |

1/4 칸 안은 **용도를 먼저 나누고, 용도 안에서 AZ 4칸**으로 나눕니다 (용도 하나 = CIDR 하나라 SG·prefix list에 한 줄로 들어감).

| 용도 | 용도 대역 | AZ당 | AZ a / b / c / d | 만드는 곳 |
|---|---|---|---|---|
| eks | `100.64.0.0/19` (1/2) | /21 | `.0.0` / `.8.0` / `.16.0` / `.24.0` | 04-eks eks-common이 만들고 05-eks-node 노드그룹이 씀 (칸: [0] mgmt /24, [1] 예비, [2-3] svc1, [4-5] svc2, [6-7] svc3 /23) |
| analytics | `100.64.32.0/20` (1/4) | /22 | `.32.0` / `.36.0` / `.40.0` / `.44.0` | 자리만 (빅데이터 유형) |
| data | `100.64.48.0/22` (1/16) | /24 | `.48.0` / `.49.0` / `.50.0` / `.51.0` | 아래 /26으로 나눔 |
| lambda | `100.64.52.0/22` (1/16) | /24 | `.52.0` ~ `.55.0` | 자리만 (기능 Lambda·배치) |
| ec2 | `100.64.56.0/22` (1/16) | /24 | `.56.0` / `.57.0` / `.58.0` / `.59.0` | 03-compute |
| 예비 | `100.64.60.0/22` (1/16) | | | |

data의 AZ별 /24 안: `db` /26 (`.0`, 03-database) · `efs` /26 (`.64`, 02-efs) · `cache` /26 (`.128`, 03-cache) · 예비 /26 (`.192`).
예) AZ a의 DB `100.64.48.0/26`, EFS `100.64.48.64/26` / AZ b의 EC2 `100.64.57.0/24`


## 대역 배치 v1 (`layout.tf`)

받은 첫 routable 대역을 **AZ별로 균등 분배**합니다(AZ 3개면 4등분하고 4번째는 예비). AZ 블록 안의 표준 /24는 다음과 같습니다.

```text
.0   /26  edge     (59)  내부용 ALB/NLB          private
.64  /27  vpce     (27)  인터페이스 endpoint     private
.96  /28  transit  (11)  TGW, private NAT        private
.112 /28  예비 (수동 서브넷용)
.128 /26  ec2      (59)  ec2-common              private
.192 /27  db       (27)  rds-common 등           private
.224 /27  public   (27)  외부용 LB, public NAT   IGW 경로 (enable_public일 때만)
```

| 받은 대역 (AZ 2개) | AZ 블록 | 배치 |
|---|---|---|
| /23 | /24 | 표준 /24만 |
| /22 | /23 | 표준 /24 + 예비 /24 |
| /21 | /22 | 표준 /24 + 예비 /24 + 예비 /23(뒤쪽 절반. EKS를 routable에 두려면 여기에 Use-eks-<노드그룹> 용도 지정 서브넷) |

- 필요한 최소 크기: AZ 1개 /24, 2개 /23, 3~4개 /22. 작으면 plan에서 막힙니다.
- **배치 규칙은 버전으로 관리합니다** (`layout_version`). 기존 버전은 수정하지 않습니다. 자세한 규칙은 `layout.tf` 상단 주석을 보세요.
- `sizing` 출력에 AZ별 서브넷, 사용 가능 IP, 예비 공간이 나옵니다(설계서용).

## 라우팅

| 서브넷 | 0.0.0.0/0 | 사내망 대역 | peering 대역 |
|---|---|---|---|
| public | → IGW | — | — |
| edge, transit | 없음 | → TGW | → peering |
| vpce | 없음 | 없음 | 없음 |
| ec2, db, eks (각 common) | → 같은 AZ public NAT (public일 때. db는 없음) | → TGW, **내부 대역 서브넷이면 → 같은 AZ private NAT** | → peering, **내부 대역이면 → private NAT** |
| efs, cache 자기 서브넷 (내부 대역 고정 칸) | 없음 | 없음 | 없음 (local만. VPC 안에서만 접근. 외부 접근이 필요하면 routable 대역 Use-efs·Use-cache 용도 지정 서브넷) |
| 용도 지정 (`purpose_subnets`) | `use`에 ec2·ec2-<용도>·eks-* 가 있으면 → 같은 AZ public NAT (public일 때) | → TGW, **내부 대역이면 → private NAT** | → peering, **내부 대역이면 → private NAT** |

내부 대역(100.64.0.0/16)은 사내망·peering 상대가 돌아오는 경로를 가질 수 없으므로, 내부 대역 서브넷에서 나가는 트래픽은 private NAT(transit 서브넷, routable IP)로 바꿔 내보냅니다. 들어오는 트래픽은 edge 서브넷의 LB를 거칩니다.

`enable_public = false`면 VPC 어디에도 인터넷 경로가 없습니다. 필요한 AWS 서비스는 VPC endpoint로 접근하므로 `interface_endpoints`를 빠뜨리지 마세요.

## EKS

01-network는 EKS 서브넷을 따로 정하지 않습니다 (`eks_placement`·`eks_subnet` 삭제). 05-eks-node가 노드그룹마다 정합니다 (내부 대역 칸 서브넷은 04-eks가 만듦).
1. 태그 `Use-eks-<노드그룹>` = true (Tier = private) 서브넷이 AZ마다 있으면 그것 → routable 배치는 `purpose_subnets`에 `use = ["eks-<노드그룹>"]` (AZ마다 /23 이상 권장, NAT·S3 게이트웨이 경로 자동)
2. 없으면 내부 대역 eks 칸의 고정 자리 (`vpc_cidrs`에 100.64.0.0/16 internal 필요)
3. 둘 다 없으면 04-eks plan 에러

## 접근자 목록 (prefix list)

사람별 접근을 prefix list로 나눠 관리합니다. `access_lists`에 있는 목록은 **항상 만들고 처음에는 IP 0개**입니다.

| 목록 | 대상 | 운영 모드 (`operation_mode = "enable"`) |
|---|---|---|
| `admin` | 관리자 | 유지 |
| `developer` | 개발자 | 유지 |
| `project_adm` | 프로젝트 수행 인력 | 각 리소스 SG에서 빠짐 (`operation = false`) |
| `project_dev` | 프로젝트 개발자 | 각 리소스 SG에서 빠짐 (`operation = false`) |

- **모든 리소스**(EC2 용도별, DB 원본·복제본·Aurora, EFS, 캐시)마다 **접근자 SG** `<접두어>-sg-<리소스>acc-01`을 따로 만들어 이 목록들을 그 리소스 포트(EC2는 03-compute `ssh_port`)로 허용하고, 서비스 SG와 함께 붙입니다. 서비스 SG(`Access-*` 대역·CSV 규칙)와 한도(60)를 나눠 쓰므로 수행 인력이 늘어도 여유가 있습니다
- **수행자 연결은 리소스마다 협의값**: 각 항목의 `project_access`(필수, true/false). `true`면 `project_adm`, `project_dev`까지, `false`면 `admin`, `developer`만 붙입니다. 비우면 plan에서 막힘 (DB CSV는 `project_access` 열)
- IP는 `src/prefix_lists.csv`에 같은 이름으로 넣습니다. IP를 바꿔도 SG는 다시 apply할 필요가 없습니다
- 목록마다 `max_entries`(기본 5)만큼 SG 규칙 한도(60)를 씁니다 (IP가 0개여도). 네 목록이면 접근자 SG마다 20. 합이 60을 넘으면 plan에서 막음
- `project_adm`, `project_dev` 삭제 순서: 운영 모드로 리소스 단계(02-efs, 03-database, 03-cache)를 다시 apply(SG에서 빠짐) → 01-network `access_lists`에서 지우고 apply (참조 중이면 AWS가 삭제를 거부)
- 이름: `<접두어>-pl-<목록>-01` (예: `hw-iac-dev-an2-pl-admin-01`)

## 수동 서브넷과 확장

1. `sizing` 출력의 `spare`에 `manual_subnets`로 직접 넣습니다(범위와 겹침을 plan에서 검사).
2. 부족하면 routable 대역을 추가(`vpc_cidrs`)하고, 그 대역에 수동 서브넷을 넣습니다. 대역 추가는 중앙 네트워크 쪽 TGW 라우트 추가가 필요합니다.

## 출력: `contract` (Parameter Store 묶음)

| 묶음 | 내용 |
|---|---|
| `base` | VPC ID, AZ, 대역, `resource_tags` |
| `subnets` | 공통 서브넷 ID, 모든 용도의 CIDR(`cidrs`), 내부 대역 칸(`internal_groups`, `internal`), 용도 지정 서브넷(`purpose`), EKS CIDR, 수동 서브넷 |
| `routing` | public/private NAT ID(AZ별), NAT 공인 IP, TGW, 사내망 대역, peering, prefix list ID, 접근자 목록(`access_lists`: id, max_entries, operation) |
| `endpoints` | endpoint ID(서비스별), gateway endpoint, endpoint SG |
| `dns` | 존 이름, private/public 존 ID, 상위 존 ID(인증서 검증용) |

기존 키는 이름을 바꾸거나 지우지 않고 추가만 합니다.
