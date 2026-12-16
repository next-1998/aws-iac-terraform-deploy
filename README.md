# aws-iac-terraform-deploy (사이트 repo)

서비스(워크로드) 계정에 사이트 하나를 배포하는 repo입니다. 공통 생성 모듈은 `aws-iac-terraform-module` repo를 같은 상위 폴더에 두고 상대경로로 씁니다.

```text
workspace/
├── aws-iac-terraform-module/   ← 생성 모듈 (태그 표준: TAGGING.md)
└── aws-iac-terraform-deploy/   ← 이 repo
```

## 이름 규칙

리소스 이름은 코드가 `<회사>-<서비스>-<환경>-<리전 코드>-<유형>-<이름>-<순번>[-<AZ>]`로 만듭니다. 접두어는 00-bootstrap `naming`에서 한 번 정합니다. 유형 코드와 예시: [NAMING.md](NAMING.md)

## 단계 구성

| 단계 | 범위 | 하는 일 | 상태 |
|---|---|---|---|
| `00-bootstrap` | **계정·리전당 1회** | state 버킷(S3 자체 잠금), 로그 버킷, **보안 기본값**(EBS CMK 기본 암호화, S3 계정 퍼블릭 차단, IMDSv2) | 구현 |
| `01-network` | 사이트 | VPC, 공통 서브넷(edge/vpce/transit/public), 용도 지정 서브넷(태그 `Use-*`·`Access-*`), 내부 대역(100.64) 배치 계산, NAT, VPC endpoint, DNS, prefix list, Flow Logs, 기존 TGW/peering 연결 | 구현 |
| `02-efs` | 사이트 | EFS 유형: `efs-common` + `efs-core` (파일 시스템마다). 02-shared와 병렬 | 구현 |
| `02-s3` | 사이트 | 업무용 S3 버킷 (`s3-core`, 버킷마다): 보안 기본값(HTTPS·TLS 1.2·암호화 강제), 접근 정책 JSON, 백업·CloudFront 태그. 02-shared·02-efs와 병렬 | 구현 |
| `02-shared` | 사이트 | 여러 유형이 같이 쓰는 것: 사이트 인증서, 알림 토픽 (`shared-common`) | 구현 |
| `03-compute` | 사이트 | EC2 유형: `ec2-common` + 용도별 (`ec2-was`, `ec2-webide` …) | 구현 |
| `03-database` | 사이트 | DB 유형: `rds-common` + 엔진 조합(`rds-postgres`·`rds-mysql`·`rds-mariadb` → `rds-core`, DB마다). RDS PostgreSQL·MySQL·MariaDB, 비밀번호는 Secrets Manager 관리 | 구현 (RDS) |
| `03-cache` | 사이트 | 캐시 유형: `cache-common` + `cache-core` (캐시마다). ElastiCache Valkey·Redis, TLS + 이름 규칙 AUTH 토큰, 자체 스냅샷 백업 | 구현 |
| `03-opensearch` | 사이트 | **선택**. 로그 검색용 OpenSearch Serverless 컬렉션 (`opensearch-core`): VPC 안에서만, 보관 기간 정책. 05-eks-node fluent-bit가 Pod 로그를 직접 보냄 | 구현 (실계정 검증 전) |
| `04-eks` | 사이트 | **EKS 클러스터**: 내부 대역 EKS 서브넷(4칸), KMS, 클러스터 역할·SG, 클러스터, access entry, 노드보다 먼저 까는 addon 3개(vpc-cni·kube-proxy·eks-pod-identity-agent), 컨트롤 플레인 로그, **EKS 관리 서버 eksadm** (routable 서브넷, 03-compute 없이 EKS만 가능). tfvars 또는 `src/cluster.csv` | 구현 |
| `05-eks-node` | 사이트 | **EKS 노드**: 노드그룹(라벨·관리 노드 taint), 나머지 addon·Pod Identity 역할, Pod·노드 로그 그룹, (선택) OpenSearch 전송, eksadm kubeconfig. tfvars 또는 `src/node_groups.csv`, `src/addons.csv` | 구현 (실계정 검증 전) |
| `06-eks-pod` | 사이트 | **관리용(플랫폼) Pod** (전부 선택형): StorageClass, AWS LB Controller, 노드 확장(CA·Karpenter 택1), Istio, Kyverno, KEDA, External Secrets, Prometheus·Grafana. 관리 노드가 따로 있으면 컨트롤러는 mgmt 노드, 데이터 플레인은 svc 노드 | 일부 구현: 기반·노드 확장·Istio·Kyverno·KEDA (mock 테스트, 실계정 검증 전) |
| `07-eks-app` | 사이트 | **선택**. **서비스용 Pod 보조 배포**: 이미 만들어진 이미지를 바로 올림 (앱 배포의 기본은 CI/CD). namespace·Deployment·Service·Ingress·PDB. 06-eks-pod 기반 사용, 관리 노드가 따로 있으면 svc 노드에만 | 구현 (mock 테스트, 실계정 검증 전) |

- 단계마다 state가 따로 있고(`<site>/<단계>/terraform.tfstate`), 값은 **Parameter Store**로 넘깁니다.
- **번호 규칙: 같은 번호는 서로 의존하지 않아 병렬로 apply해도 되는 단계**입니다. 앞 번호 단계의 값을 읽는 단계는 번호를 하나 올립니다.
  - `02-shared`와 `02-efs`는 01-network만 읽어 서로 병렬입니다. 03 단계들이 02 단계를 읽습니다.
  - 03 단계는 **유형별로 나눕니다** (`03-compute`, `03-database` …). 유형마다 state가 하나이고, 유형끼리는 서로 영향을 주지 않습니다.
  - `04-eks`는 01·02만 읽어 EC2(03-compute) 없이도 만들 수 있고 (eksadm 포함), `05-eks-node`는 04-eks를, `06-eks-pod`는 05-eks-node를 읽습니다.
- 조합 코드는 `deployment/`에 있고 단계 폴더가 호출합니다.
  - 1차 조합 `<유형>-common`: 리소스를 만들 때 필요한 것 (서브넷, 공통 SG, IAM, Lambda …)
  - 2차 조합 `<유형>-<용도>`: 만들려는 목적 리소스 (서버, 개별 SG, ALB …)
- ALB/NLB는 네트워크 단계에서 만들지 않습니다. 필요한 리소스(예: `ec2-was`)를 만들 때 같이 만듭니다.

```text
Parameter Store
/iac/_account/00-bootstrap/state | logs | ebs
/iac/<site>/01-network/base | subnets | routing | endpoints | dns
/iac/<site>/02-shared/shared
/iac/<site>/03-compute/ec2
/iac/<site>/03-database/rds
/iac/<site>/03-opensearch/opensearch
```

## 배포 방식 (00-bootstrap `deploy_mode`)

| | `standalone` (기본) | `with_cicd` | `service` |
|---|---|---|---|
| 구성 | CI/CD 없음, 작업자 PC에서 모든 단계 | 한 계정에 CI/CD(cicd repo)와 사이트를 같이 | DevOps 계정 CI/CD가 이 서비스 계정을 배포 |
| 00-bootstrap | PC | PC | PC (이 계정) |
| 01 ~ 07 | PC | GitLab Runner (같은 계정 실행 역할 assume) | GitLab Runner (이 계정 실행 역할 assume, 교차 계정) |
| 계정·리전 기본값 (EBS 기본 암호화·키, IMDSv2, S3 계정 퍼블릭 차단, Backup 리전 설정), CloudTrail, RDSOSMetrics | 이 단계 | **cicd repo 00-bootstrap** (여기서 건너뜀) | 이 단계 |
| 실행 역할 `<접두어>-role-terraform-01` | 없음 | 만듦 (같은 계정 `*-role-runner-01`만 신뢰) | 만듦 (`cicd_runner.account_id`의 `*-role-runner-01`만 신뢰) |
| TGW | 고객 TGW 또는 없음 | 같은 계정 TGW (`tgw_id`) | DevOps TGW를 RAM으로 공유받음. RAM 조직 공유가 꺼져 있으면 같은 조직이어도 초대 수락 필요 ([CHECKLIST.md](CHECKLIST.md) 3장) |
| EKS 06·07 접속 | PC: VPN·사내 DNS 또는 SSM 포트 포워딩 (06 README 0장) | Runner: 01 `resolver_inbound` + `Use-ekscp` + cicd 01 `dns_forwards` + 04 클러스터 SG 443 | 같음 |
| IAM API (06이 역할을 만듦) | PC 인터넷 | Runner NAT·프록시 (cicd 03-runner `egress`) | 같음 |

- 항목별 값(`manage_*`, `cloudtrail.enabled`)을 넣으면 방식 기본값보다 우선합니다.
- 실행 역할 ARN(00-bootstrap 출력 `deploy_mode.exec_role`)은 cicd repo 03-runner `execution_role.arns`, 파이프라인 `config/accounts.csv` `role_name`(역할 이름), 06·07을 Runner에서 돌리면 04-eks `eks_cluster.admin_role_arns`에 넣습니다.
- `with_cicd`: cicd repo 00-bootstrap은 `/iac/_devops/00-bootstrap`에 값을 남기므로 이 repo(`/iac/_account/00-bootstrap`)와 겹치지 않습니다. VPC 이름(`naming.vpc`)은 두 repo가 다르게 정합니다.
- 서버 볼륨(eksadm, 03-compute, EKS 노드)은 00-bootstrap ebs 키를 직접 지정하므로 계정 EBS 기본 키를 누가 관리하든 이 사이트 키로 암호화됩니다.
- Control Tower(조직 단위 계정 생성·기본값)는 이 값에 넣지 않았습니다. 구성할 때 따로 설계합니다.

## 배포 순서

```bash
# 0. 계정당 한 번
cd 00-bootstrap && terraform init && terraform apply

# 1~3. 사이트마다 (backend.hcl.example을 backend.hcl로 복사해 값 입력)
cd 01-network  && terraform init -backend-config=backend.hcl && terraform apply
cd 02-shared   && terraform init -backend-config=backend.hcl && terraform apply
cd 03-compute  && terraform init -backend-config=backend.hcl && terraform apply   # 03-database도 같은 방식
```

- `backend.hcl`의 `bucket`은 00-bootstrap이 만든 state 버킷 `<접두어>-s3-tfstate-01`입니다 (00-bootstrap 출력 `backend_hcl_example` 참고).
- state 버킷이나 key를 바꾼 뒤 init하면 "Backend configuration changed"로 멈춥니다. 옮길 state가 없으면(새로 배포) `terraform init -reconfigure -backend-config=backend.hcl`, 기존 state를 새 버킷으로 옮기려면 `-migrate-state`를 씁니다.

**삭제는 번호의 반대 순서**(05 → 04 → 03-compute·03-database → 02-shared → 01 → 00)입니다. 01을 먼저 지우면 Parameter Store 값이 사라져 다음 단계를 정리할 수 없습니다.

## GitLab 파이프라인

DevOps 계정 GitLab Runner로 배포할 때는 [ci/README.md](ci/README.md)를 봅니다 (`.gitlab-ci.yml`). MR은 바뀐 단계를 검사·plan하고, 웹 실행에서 환경(`ENV` = dev·stg·prd)·단계를 골라 apply합니다. 환경 ↔ 계정 매핑은 `config/accounts.csv`, 환경 값은 `config/<환경>/`, 리소스 CSV는 `<이름>.<환경>.csv`가 있으면 그것을 씁니다 ([config/README.md](config/README.md)). 도구는 도구 버킷(S3)에서 받습니다.

**배포 전 준비 목록**(정할 것, DevOps·서비스 계정 작업, 파이프라인 설정, 단계 사이 작업)은 [CHECKLIST.md](CHECKLIST.md)에 있습니다.

## 사전 요청 사항 (이 코드 밖의 작업)

| # | 대상 | 내용 | 언제 |
|---|---|---|---|
| 1 | 네트워크팀 | **routable 대역 할당** (AZ 2개 /23, 3~4개 /22, EKS를 routable에 두면 더 큼) | 01 전 |
| 2 | 중앙 네트워크 계정 | TGW RAM 공유 **자동 수락**, attachment **자동 승인** | TGW 연결 시 |
| 3 | 중앙 네트워크 계정 | 우리 attachment의 TGW 라우트 테이블 연결·전파, 사이트 대역 경로 | TGW 연결 시 |
| 4 | 중앙 네트워크 계정 | 사내망에서 private 존을 조회하려면 Resolver inbound 설정 | 내부 도메인 사용 시 |
| 5 | 중앙 로그 계정 | 버킷 정책에 이 계정의 Flow Logs, ELB 로그 전달 허용 (SSE-S3). CloudWatch Logs는 중앙 destination 정책에 이 계정 구독 허용 (`cloudwatch_logs_destination_arn`) 또는 중앙 버킷 정책에 이 계정 Firehose role 쓰기 허용 | 중앙 로그 사용 시 |
| 6 | 네트워크팀 | 새 routable 대역을 추가하면 TGW 라우트 추가 | 확장 시 |
| 7 | 중앙 보안(KMS) 계정 | 중앙 CMK를 쓸 때: 용도별 키 ARN 전달, 키 정책에 이 계정 사용 권한 + 서비스 권한(CloudWatch Logs: `logs.<리전>.amazonaws.com`, 알림: `cloudwatch.amazonaws.com`, EBS ASG: AutoScaling 서비스 연결 역할) | `central_kms_key_arns` 사용 시 |

## 테스트 (mock provider, AWS 접속 없음)

```bash
terraform -chdir=tests       init && terraform -chdir=tests       test   # 조합 코드 통합 (대역 배치, 규칙)
terraform -chdir=00-bootstrap init && terraform -chdir=00-bootstrap test
terraform -chdir=01-network  init -backend=false && terraform -chdir=01-network  test
terraform -chdir=02-shared   init -backend=false && terraform -chdir=02-shared   test
terraform -chdir=03-compute  init -backend=false && terraform -chdir=03-compute  test
bash tests/nested_checks.sh   # 참조하지 않는 자식 모듈 검사(입력 검사, ALB, SG CSV)도 plan을 막는지
```

mock 테스트는 AWS 쪽 제한(권한, 한도, AZ별 지원 인스턴스)을 확인하지 못합니다. 고객사에 적용하기 전에 테스트 계정에서 실제 plan/apply를 권장합니다.

## 참고
- `legacy/`: 이전 구조 코드 (참고용, 실행하지 않음)
- 리소스별 CSV 입력은 나중에 추가 예정입니다. 입력은 이름을 키로 하는 목록 형태로 유지합니다.
