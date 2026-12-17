# 04-eks — EKS 클러스터

EKS 클러스터 하나(프로젝트당)를 만듭니다. state 하나. **노드그룹·나머지 addon·Pod 로그는 [05-eks-node](../05-eks-node/README.md)** (2026-12-03 분리).

| 폴더 | 리소스 |
|---|---|
| `deployment/eks-common` | 내부 대역 EKS 칸 서브넷 4개(mgmt, svc1~3)·라우트 테이블, EKS 키 `<np>-kms-eks-01`, 클러스터 역할 `<np>-role-eks<키>-01`, 클러스터 SG `<np>-sg-eks<키>-01`, 컨트롤 플레인 로그 그룹 |
| `deployment/eks-pod-roles` | vpc-cni Pod Identity 역할 `<np>-role-podcni-01` (05-eks-node도 같은 모듈로 addon 역할을 만듦) |
| `deployment/eks-cluster` | 클러스터 `<np>-eks-<키>-01`, OIDC provider(IRSA), access entry(클러스터 관리자), 노드보다 먼저 까는 addon 3개 |
| `deployment/eksadm-common` | EKS 관리 서버 1차 조합: 서브넷 결정(태그 `Use-eksadm` → `Use-ec2`), 서버 접근 SG `<np>-sg-eksadmcommon-01`(규칙은 `ec2-common/src/sg_rules.csv`), 접근자 목록·SSH 포트 |
| `deployment/ec2-eksadm` | EKS 관리 서버 `<np>-ec2-eksadm-01-<az>`, 역할, SG, 도구 설치 ([README](../deployment/ec2-eksadm/README.md)) |

읽는 값: `/iac/<site>/01-network/*`, `/iac/<site>/02-shared/shared`(백업 태그), `/iac/_account/00-bootstrap/kms`(logs 키), `/iac/_account/00-bootstrap/tools`(eksadm 도구 버킷). **03-compute는 읽지 않음** (EC2 없이 EKS만 가능)
결과: `/iac/<site>/04-eks/cluster` (주소, CA, OIDC, 버전, 클러스터 SG, 칸 서브넷 ID·CIDR, base addon 버전, `cni` 역할, `eksadm`) → 05-eks-node, 06-eks-pod

배포 순서: 01-network(EKS endpoint, eksadm 서브넷) → 02-shared → **04-eks** (eksadm 포함) → 05-eks-node. 03-compute는 필요 없음

## 설정: tfvars 또는 `src/cluster.csv`

`eks_cluster`(tfvars) 또는 `src/cluster.csv` 한 줄 중 **한 곳에만** 적습니다 (둘 다면 plan에서 막음). 열 설명은 [src/README.md](src/README.md), 예제는 `src/cluster.example.csv`.
`eks_cluster = null`이고 CSV도 없으면 아무것도 만들지 않습니다.

## 클러스터 (보안 기본값)

| 항목 | 값 |
|---|---|
| API endpoint | private만 (`endpoint_public_access = false`). 접속은 EKS 관리 서버(eksadm, 이 단계가 만듦) |
| 인증 | access entry만 (`API`). aws-auth ConfigMap 안 씀. 만든 주체에게 자동 관리자 권한 없음 |
| 클러스터 관리자 | Terraform 실행 역할(05-eks-node·06-eks-pod가 Kubernetes 리소스를 만듦) + eksadm 역할 + `admin_role_arns` → AmazonEKSClusterAdminPolicy. **다른 역할로 apply하면 이전 실행 역할 등록은 빠짐** (코드 = 환경) |
| secrets 암호화 | EKS 키 (`central_kms_key_arns.eks`면 중앙 키) |
| 컨트롤 플레인 로그 | 5종 모두 → `/aws/eks/<클러스터>/cluster` (미리 만듦, logs 키, `log_retention_days` 기본 14일) → S3 `<VPC>/eks/<클러스터>/cluster/` |
| 기본 addon 자동 설치 | 끔 (`bootstrap_self_managed_addons = false`). addon은 모두 코드로 |
| API 443 | 클러스터 SG에 eksadm SG만 허용. 그 밖은 `deployment/eks-common/src/sg_rules.csv` (sg: `cluster`) |
| 삭제 보호 | `operation_mode = "enable"` 또는 `deletion_protection.eks` |
| 백업 | `backup_plans` → 태그 `Backup-<plan> = true` → 02-shared AWS Backup이 클러스터 상태(Kubernetes 리소스) + PV 백업 |
| 지원 | `support_type = STANDARD` (표준 지원이 끝나면 AWS가 자동 업그레이드. EXTENDED는 추가 비용) |

## 서브넷

| 항목 | 값 |
|---|---|
| 내부 대역 EKS 칸 (AZ당 /21) | VPC에 내부 대역(100.64)이 있으면 **4칸 모두** 04-eks가 만듦: `[0]` mgmt /24, `[1]` 예비 /24, `[2-3]` svc1 /23, `[4-5]` svc2 /23, `[6-7]` svc3 /23. 05-eks-node 노드그룹이 `slot`으로 골라 씀 |
| 라우팅 (칸 서브넷) | 0.0.0.0/0 → public NAT (enable_public일 때), 사내망·peering → 같은 AZ private NAT (있을 때), S3/DynamoDB gateway endpoint |
| 컨트롤 플레인 ENI | 태그 `Use-eks-<control_plane_node_group>` = true (Tier = private) 서브넷이 AZ마다 있으면 그것 (routable 배치), 없으면 mgmt 칸. AZ 2개 이상 필요 (없으면 plan 에러) |

## DNS 전달 값 (DevOps Runner용, 2026-12-17)

GitLab Runner(DevOps VPC)가 이 클러스터 비공개 API 주소를 조회하도록, 전달 규칙에 필요한 값을 Parameter Store에 남깁니다. 규칙은 cicd repo 01-network(`dns_from_sites`)가 이 값을 읽어 만듭니다 (DNS 전달은 CI/CD 영역).

| 항목 | 값 |
|---|---|
| 경로 | `/iac/<site>/04-eks/dns-forward` = `{ domain = endpoint 이름(소문자), target_ips = 01-network Resolver inbound IP, cluster }` |
| 만드는 조건 | 00-bootstrap `deploy_mode` = `with_cicd`·`service` **이고** 01-network `resolver_inbound.enabled = true` (standalone이거나 inbound가 없으면 만들지 않음, 출력 `dns_forward.reason`) |
| `service` (계정 분리) | 이 파라미터만 RAM으로 DevOps 계정(00-bootstrap `cicd_runner.account_id`)에 공유 (`<접두어>-ram-dnsfwd-01`). 공유는 advanced 등급만 가능 (파라미터 1개, 유료). 값은 String (비밀 아님) |
| `with_cicd` (같은 계정) | 공유 없음 |
| 읽는 값 | `/iac/_account/00-bootstrap/deploy` (배포 방식, Runner 계정). **2026-12-17 이전에 만든 계정은 00-bootstrap을 다시 apply** (없으면 `ParameterNotFound`) |

클러스터를 새로 만들면 endpoint 이름이 바뀌므로 cicd 01-network를 다시 apply합니다.

## 노드보다 먼저 까는 addon (base addon)

| addon | 역할 | 버전 |
|---|---|---|
| vpc-cni | `cni` (AmazonEKS_CNI_Policy, Pod Identity, SA `kube-system/aws-node`) | `vpc_cni_version` |
| kube-proxy | - | `kube_proxy_version` |
| eks-pod-identity-agent | - | `pod_identity_agent_version` |

버전을 비우면 클러스터 버전의 EKS 기본 버전 (AWS가 기본 버전을 바꾸면 apply 때 따라감). 나머지 addon은 05-eks-node `src/addons.csv`.

## EKS 관리 서버 (eksadm)

**2026-12-04 03-compute에서 이동 (사용자 결정)**: EC2 단계 없이 EKS만 만들 수 있게 클러스터와 함께 만듭니다. EKS가 없는 프로젝트의 bastion은 따로 만듭니다.

| 항목 | 값 |
|---|---|
| 설정 | tfvars `eksadm` (`enabled` 기본 true, `ami`·`project_access` 필수, `tools`, `packages`, 데이터 디스크 `ebs_volumes`(예시 `/data` 100GB, `docker_data_root = "/data/docker"`) 등), `ssh_port` (사이트 전체, 03-compute와 같은 값) |
| 서브넷 (routable) | 01-network 태그 `Use-eksadm` 서브넷(`purpose_subnets` `use = ["eksadm"]`) → 없으면 `Use-ec2` 서브넷 → 둘 다 없으면 plan 에러. 내부 대역(100.64)에는 두지 않음 |
| 서버 접근 | 서버 접근 SG(`ec2-common/src/sg_rules.csv`, 모든 EC2와 같은 규칙) + 접근자 SG(01-network `access_lists` → SSH) |
| 클러스터 | 클러스터 SG에 eksadm SG → 443 허용, eksadm 역할을 관리자로 등록 (키 `eksadm`. 실행 역할이 eksadm 역할이면 한 번만) |
| 끄기 | `eksadm.enabled = false` → 서버·443 허용·관리자 등록 없음, 경고만. 클러스터 접속 경로는 사이트가 따로 (`sg_rules.csv`, `admin_role_arns`) |
| 자동 증설·주말 중지 | 02-shared Lambda(`ec2-ops`)를 씀: `eksadm.root_auto_grow`·`ebs_volumes[].auto_grow`(02-shared `ebs_auto_grow.enabled` 필요, 없으면 plan 에러), `eksadm.weekend_stop_enable`(02-shared `ec2_weekend_stop.enabled`일 때 동작). 기본 꺼짐 |
| 네트워크 | 내부망 연결이 주 용도 → routable 서브넷만, EKS 대역(100.64) 안 씀 |
- kubeconfig는 05-eks-node가 만듦 (SSM 연결 `<np>-ssa-eksadmkube-01` → `/etc/iac/kube/config`)

## 폐쇄망 VPC endpoint

`enable_public = false`면 01-network에 아래가 있어야 합니다 (없으면 plan 에러).
interface: `ec2`, `ecr.api`, `ecr.dkr`, `sts`, `logs`, `monitoring`, `eks`, `eks-auth`(Pod Identity), `elasticloadbalancing` / gateway: `s3` (ECR 이미지 레이어)
addon 이미지는 AWS 리전 ECR에서 받으므로 인터넷이 없어도 설치됩니다.
