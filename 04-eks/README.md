# 04-eks — EKS 클러스터

EKS 클러스터 하나(프로젝트당)를 만듭니다. state 하나. **노드그룹·나머지 addon·Pod 로그는 [05-eks-node](../05-eks-node/README.md)** (2026-12-03 분리).

| 폴더 | 리소스 |
|---|---|
| `deployment/eks-common` | 내부 대역 EKS 칸 서브넷 4개(mgmt, svc1~3)·라우트 테이블, EKS 키 `<np>-kms-eks-01`, 클러스터 역할 `<np>-role-eks<키>-01`, 클러스터 SG `<np>-sg-eks<키>-01`, 컨트롤 플레인 로그 그룹 |
| `deployment/eks-pod-roles` | vpc-cni Pod Identity 역할 `<np>-role-podcni-01` (05-eks-node도 같은 모듈로 addon 역할을 만듦) |
| `deployment/eks-cluster` | 클러스터 `<np>-eks-<키>-01`, OIDC provider(IRSA), access entry(클러스터 관리자), 노드보다 먼저 까는 addon 3개 |

읽는 값: `/iac/<site>/01-network/*`, `/iac/<site>/02-shared/shared`(백업 태그), `/iac/<site>/03-compute/ec2`(eksadm), `/iac/_account/00-bootstrap/kms`(logs 키)
결과: `/iac/<site>/04-eks/cluster` (주소, CA, OIDC, 버전, 클러스터 SG, 칸 서브넷 ID·CIDR, base addon 버전, `cni` 역할) → 05-eks-node, 06-eks-pod

배포 순서: 01-network(EKS endpoint) → 02-shared → 03-compute(eksadm) → **04-eks** → 05-eks-node

## 설정: tfvars 또는 `src/cluster.csv`

`eks_cluster`(tfvars) 또는 `src/cluster.csv` 한 줄 중 **한 곳에만** 적습니다 (둘 다면 plan에서 막음). 열 설명은 [src/README.md](src/README.md), 예제는 `src/cluster.example.csv`.
`eks_cluster = null`이고 CSV도 없으면 아무것도 만들지 않습니다.

## 클러스터 (보안 기본값)

| 항목 | 값 |
|---|---|
| API endpoint | private만 (`endpoint_public_access = false`). 접속은 03-compute EKS 관리 서버(eksadm) |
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

## 노드보다 먼저 까는 addon (base addon)

| addon | 역할 | 버전 |
|---|---|---|
| vpc-cni | `cni` (AmazonEKS_CNI_Policy, Pod Identity, SA `kube-system/aws-node`) | `vpc_cni_version` |
| kube-proxy | - | `kube_proxy_version` |
| eks-pod-identity-agent | - | `pod_identity_agent_version` |

버전을 비우면 클러스터 버전의 EKS 기본 버전 (AWS가 기본 버전을 바꾸면 apply 때 따라감). 나머지 addon은 05-eks-node `src/addons.csv`.

## EKS 관리 서버 (eksadm)

- 03-compute contract `ec2.eksadm`(instance_id, role_arn, sg_id)를 읽음. 없으면 경고만 (API 허용·관리자 등록 없음)
- 04-eks: 클러스터 SG에 eksadm SG → 443 허용, eksadm 역할 access entry
- kubeconfig는 05-eks-node가 만듦 (SSM 연결 `<np>-ssa-eksadmkube-01` → `/etc/iac/kube/config`)

## 폐쇄망 VPC endpoint

`enable_public = false`면 01-network에 아래가 있어야 합니다 (없으면 plan 에러).
interface: `ec2`, `ecr.api`, `ecr.dkr`, `sts`, `logs`, `monitoring`, `eks`, `eks-auth`(Pod Identity), `elasticloadbalancing` / gateway: `s3` (ECR 이미지 레이어)
addon 이미지는 AWS 리전 ECR에서 받으므로 인터넷이 없어도 설치됩니다.
