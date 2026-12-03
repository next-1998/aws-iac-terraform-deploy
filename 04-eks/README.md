# 04-eks

EKS 클러스터 하나(프로젝트당)와 노드그룹, addon을 만듭니다. state 하나.

| 폴더 | 리소스 |
|---|---|
| `deployment/eks-common` | 노드 서브넷·라우트 테이블, EKS 키 `<np>-kms-eks-01`, 클러스터 역할 `<np>-role-eks<키>-01`, 클러스터 SG `<np>-sg-eks<키>-01`, 로그 그룹, Pod Identity 역할 `<np>-role-pod<역할 키>-01` |
| `deployment/eks-cluster` | 클러스터 `<np>-eks-<키>-01`, OIDC provider(IRSA), access entry(클러스터 관리자), 노드보다 먼저 깔 addon (vpc-cni, kube-proxy, eks-pod-identity-agent) |
| `deployment/eks-nodegroup` | 노드그룹마다 노드 역할 `<np>-role-ng<키>-01`, SG `<np>-sg-ng<키>-01`, launch template `<np>-lt-ng<키>-01`, 노드그룹 `<np>-ng-<키>-01` |
| `deployment/eks-addons` | 나머지 addon, Network Flow Monitor, EKS 관리 서버 kubeconfig |

읽는 값: `/iac/<site>/01-network/*`, `/iac/<site>/02-shared/shared`(백업 태그), `/iac/<site>/03-compute/ec2`(eksadm), `/iac/_account/00-bootstrap/kms`(logs, ebs 키)
결과: `/iac/<site>/04-eks/cluster` (주소, CA, OIDC, 노드그룹, addon 버전, 로그 그룹, Pod Identity 역할) → 05-pod

배포 순서: 01-network(EKS endpoint) → 02-shared → 03-compute(eksadm) → **04-eks**

## 클러스터 (보안 기본값)

| 항목 | 값 |
|---|---|
| API endpoint | private만 (`endpoint_public_access = false`). 접속은 03-compute EKS 관리 서버(eksadm) |
| 인증 | access entry만 (`API`). aws-auth ConfigMap 안 씀. 만든 주체에게 자동 관리자 권한 없음 |
| 클러스터 관리자 | Terraform 실행 역할(05-pod가 Kubernetes 리소스를 만듦) + eksadm 역할 + `admin_role_arns` → AmazonEKSClusterAdminPolicy. **다른 역할로 apply하면 이전 실행 역할 등록은 빠짐** (코드 = 환경) |
| secrets 암호화 | EKS 키 (`central_kms_key_arns.eks`면 중앙 키) |
| 컨트롤 플레인 로그 | 5종 모두 → `/aws/eks/<클러스터>/cluster` (미리 만듦, logs 키, 14일) → S3 `<VPC>/eks/<클러스터>/cluster/` |
| 기본 addon 자동 설치 | 끔 (`bootstrap_self_managed_addons = false`). addon은 모두 코드로 |
| API 443 | 클러스터 SG에 eksadm SG만 허용. 그 밖은 `deployment/eks-common/src/sg_rules.csv` (sg: `cluster`) |
| 삭제 보호 | `operation_mode = "enable"` 또는 `deletion_protection.eks` |
| 백업 | `backup_plans` → 태그 `Backup-<plan> = true` → 02-shared AWS Backup이 클러스터 상태(Kubernetes 리소스) + PV 백업 |
| 지원 | `support_type = STANDARD` (표준 지원이 끝나면 AWS가 자동 업그레이드. EXTENDED는 추가 비용) |

## 노드그룹

**managed node group + launch template 전용.**

| 항목 | 값 |
|---|---|
| 서브넷 | 1) 태그 `Use-eks-<노드그룹>` = true (Tier = private) 서브넷이 AZ마다 있으면 그것 (routable 배치: 01-network `purpose_subnets`에 `use = ["eks-<노드그룹>"]`) 2) 없으면 내부 대역 EKS 칸(AZ당 /21)의 고정 자리 3) 둘 다 없으면 plan 에러 |
| 내부 대역 EKS 칸 | `[0]` mgmt /24, `[1]` 예비 /24, `[2-3]` svc1 /23, `[4-5]` svc2 /23, `[6-7]` svc3 /23. 같은 칸 노드그룹은 서브넷을 같이 씀 |
| 라우팅 (자기 서브넷, 내부 대역) | 0.0.0.0/0 → public NAT (enable_public일 때), 사내망·peering → 같은 AZ private NAT (있을 때), S3/DynamoDB gateway endpoint |
| AMI | `ami_id`(custom, 고객 보안 이미지)가 **최우선**: launch template에 AMI + nodeadm user_data(코드가 만듦). 없으면 EKS 최적화 AL2023의 그 클러스터 버전 최신 release → **AWS가 새 AMI를 내면 다음 apply 때 노드 순차 교체**. 교체를 막으려면 `ami_id`를 정함 |
| SG | 노드에 [EKS 클러스터 SG, 노드그룹 SG]. 노드그룹 SG 규칙은 `deployment/eks-nodegroup/src/<노드그룹>.sg_rules.csv` (sg: `node`, 대상 `sg:cluster` 가능) |
| 디스크 | gp3, ebs 키 암호화, 노드와 함께 삭제 |
| IMDS | IMDSv2 필수, hop limit 기본 **2** (Pod가 노드 역할 사용 가능). 1이면 Pod는 Pod Identity·IRSA로만 권한 (보안 강화) |
| 노드 역할 | AmazonEKSWorkerNodePolicy, ECR 읽기, SSM, CloudWatch Agent (EC2 공통 필수) + 로그 그룹 생성 거부. VPC CNI 권한은 노드 역할에 없음 (vpc-cni Pod Identity) |
| 노드 수 검사 | `max_size` × 노드당 최대 IP(ENI 수 × ENI당 IP, VPC CNI 최악) ≤ 서브넷 IP 합. 넘으면 plan 에러 ("최대 N대") |
| 자동 복구 | node repair 켬 (eks-node-monitoring-agent와 같이) |
| mgmt 칸 | 노드그룹 중 하나는 `slot = "mgmt"` (컨트롤 플레인 ENI, 시스템 Pod) |
| 역할 라벨 (자동) | `iac/role = mgmt` (mgmt 칸) / `iac/role = svc` (svc1~3 칸). 사이트 `labels`와 합치고 코드 값 우선. custom AMI 노드그룹은 라벨이 nodeadm에 들어가므로 바뀌면 노드 순차 교체 |
| 관리·서비스 Pod 배치 | mgmt + svc 노드그룹이 함께 있으면 `placement.separated = true` → 05-pod(관리용)는 `iac/role = mgmt`, 06-app(서비스용)은 `iac/role = svc` 노드에만. mgmt만 있으면 같은 노드 공유. 계약 `cluster.placement`, `cluster.node_groups.<키>.{slot, role, labels, taints}` (`placement.tf`) |

## addon

**켜기·끄기·버전: `src/addons.csv`** (`no, name, enabled, version, memo`). 버전을 비우면 클러스터 버전의 EKS 기본 버전 (AWS가 기본 버전을 바꾸면 apply 때 따라감).
**설정 JSON: tfvars `eks_addon_configs`** (addon 이름 → JSON, `aws eks describe-addon-configuration` 스키마).
권한(Pod Identity 역할)과 설치 순서는 코드가 addon 이름으로 정합니다 (`addons.tf`).

| addon | 기본 | 순서 | Pod Identity 역할 키 (정책) |
|---|---|---|---|
| vpc-cni | 필수 | 노드 전 | `cni` (AmazonEKS_CNI_Policy) |
| kube-proxy, eks-pod-identity-agent | 필수 | 노드 전 | - |
| coredns | 필수 | 노드 후 | - |
| aws-ebs-csi-driver | 켬 | 노드 후 | `ebscsi` (AmazonEBSCSIDriverPolicyV2 + ebs 키 사용) |
| aws-efs-csi-driver | 켬 | 노드 후 | `efscsi` (AmazonEFSCSIDriverPolicy), `efsnode` (AmazonElasticFileSystemsUtils) |
| amazon-cloudwatch-observability | 켬 | 노드 후 | `cwagent` (CloudWatchAgentServerPolicy). **지표만** (containerLogs 끔, 코드 강제). **Application Signals 끔** (코드 기본값: 켜면 모든 Pod에 Java·Node·Python·.NET 계측 에이전트를 자동 주입. 필요하면 `eks_addon_configs`로 켬) |
| eks-node-monitoring-agent, metrics-server, kube-state-metrics, cert-manager | 켬 | 노드 후 | - |
| adot | 끔 | cert-manager 뒤 | `adotprom`, `adototlp`, `adotlogs`. **이미지가 ECR Public(public.ecr.aws, 인터넷)** → 인터넷 없는 VPC(`enable_public = false`)에서 켜면 plan 에러 |
| aws-network-flow-monitoring-agent | 켬 | 노드 후 | `nfm`. 켜면 Network Flow Monitor 범위·VPC 모니터도 만듦 (감시 대상별 과금) |
| fluent-bit | 켬 | 노드 후 | `fluentbit` (미리 만든 Pod·노드 로그 그룹에 쓰기만) |
| aws-mountpoint-s3-csi-driver | 끔 | | `s3csi` (정책 없음 → `eks_addon_policy_arns.s3csi`에 버킷 권한) |
| aws-fsx-csi-driver | 끔 | | `fsxcsi` (AmazonFSxFullAccess) |
| aws-ec2-local-instance-store-csi-driver, snapshot-controller, aws-secrets-store-csi-driver-provider, aws-guardduty-agent, prometheus-node-exporter | 끔 | | - |
| aws-privateca-connector-for-kubernetes | 끔 | | `pca` (Private CA 필요) |
| external-dns | 끔 | | `extdns` (01-network private zone 레코드만) |

- 필수 addon을 끄거나, adot를 켜고 cert-manager를 끄면 plan 에러
- AWS Load Balancer Controller는 addon이 아니라 05-pod에서 helm으로 설치
- 설정 합치는 순서: 코드 기본값(cloudwatch-observability applicationSignals) → `eks_addon_configs` → 코드 강제값(fluent-bit config·tolerations, cloudwatch-observability containerLogs). 최상위 키 단위로 덮어씀

## 로그

| 로그 | CloudWatch 로그 그룹 (Terraform이 미리 만듦, logs 키, 14일) | 수집 |
|---|---|---|
| 컨트롤 플레인 | `/aws/eks/<클러스터>/cluster` | EKS |
| Container Insights 지표 | `/aws/containerinsights/<클러스터>/performance` | cloudwatch-observability |
| Pod (namespace별) | `/<VPC>/eks/<클러스터>/pod/<namespace>` (`eks_log_namespaces`) | fluent-bit |
| Pod (그 밖) | `/<VPC>/eks/<클러스터>/pod/_others` (kube-system 등 목록에 없는 namespace) | fluent-bit |
| 노드 | `/<VPC>/eks/<클러스터>/node` (kubelet, containerd) | fluent-bit |

- S3 보관은 00-bootstrap 계정 구독 (`<VPC>/eks/…`, `<VPC>/containerinsights/…`)
- fluent-bit: 로그 스트림 `<pod>.<container>`, 디스크 버퍼(출력이 막혀도 유실 줄임), taint 노드에도 뜸, 로그 그룹 자동 생성 끔
- namespace를 목록에 추가하고 apply하면 그 다음 로그부터 새 그룹으로 감 (그 전 로그는 `_others`)
- **OpenSearch 전송 (선택)**: `eks_logs_to_opensearch = true`면 fluent-bit에 `opensearch` 출력을 추가합니다 (03-opensearch 먼저 배포).
  - Pod 로그만 (`eks_opensearch_namespaces`, 비우면 모든 Pod). 노드 로그는 보내지 않음
  - Serverless SigV4(`aoss`). 설정 기본값은 homenic `aws-for-fluent-bit` 기준 (`03-opensearch/README.md` 6장)
  - 인덱스는 namespace별 (CloudWatch 로그 그룹과 같은 기준):
    - `eks_log_namespaces`의 namespace → `<클러스터 이름>-<namespace>-YYYY-MM-DD`
    - 나머지 → `<클러스터 이름>-_others-YYYY-MM-DD`
    - 이유: OpenSearch는 인덱스 안에서 필드 이름마다 형식이 하나라, 앱끼리 같은 필드를 다른 형식(숫자/문자/객체)으로 쓰면 뒤에 온 로그가 거부됨 (실계정 확인, `03-opensearch/README.md` 10장)
  - 앱 JSON 로그 필드는 `log_processed.<필드>` 아래에 들어감 (`Merge_Log_Key`, CloudWatch도 같음). 앱의 `@timestamp` 등이 시스템 필드를 덮어쓰지 않음
  - ⚠️ 남은 제약 (운영 시 주의):
    - 같은 namespace 안, `_others` 안에서는 형식 충돌이 남음 → 거부된 로그는 OpenSearch에서만 빠짐 (CloudWatch에는 남음, fluent-bit 로그에 `mapper_parsing_exception`). 앱 로그 필드 형식 규약으로 관리
    - 인덱스 수 = (namespace 수 + 1) × 보관 일수. 보관을 길게 잡고 namespace가 많으면 Serverless 컬렉션 인덱스 한도 확인
    - Dashboards 인덱스 패턴을 `<클러스터 이름>-*`로 넓게 잡으면 인덱스마다 형식이 다른 필드는 "conflict"로 표시되어 집계·시각화에 못 씀 (검색은 됨) → namespace별 패턴 사용
    - Logs Insights 쿼리·메트릭 필터도 `log_processed.<필드>` 경로를 써야 함
  - CloudWatch 출력과 독립: OpenSearch가 막혀도 CloudWatch → S3 보관은 계속
  - 권한: fluentbit Pod Identity 역할에 IAM `aoss:APIAccessAll` + 이 단계가 만드는 data access 정책 `<접두어>-os-eks<클러스터 키>` (인덱스 `<클러스터 이름>-*` 쓰기만)
  - 추가 VPC endpoint·SG 불필요 (03-opensearch가 01-network VPC endpoint 서브넷·공용 SG에 endpoint를 둠, 노드는 EKS 클러스터 SG로 나감)

## EKS 관리 서버 (eksadm)

- 03-compute contract `ec2.eksadm`(instance_id, role_arn, sg_id)를 읽음. 없으면 경고만 (API 허용·kubeconfig 없음)
- kubeconfig: SSM 연결 `<np>-ssa-eksadmkube-01`이 `/etc/iac/kube/config` + `/etc/profile.d/iac-kubeconfig.sh` → 모든 사용자가 바로 `kubectl` (토큰은 인스턴스 역할로 `aws eks get-token`)

## 폐쇄망 VPC endpoint

`enable_public = false`면 01-network에 아래가 있어야 합니다 (없으면 plan 에러).
interface: `ec2`, `ecr.api`, `ecr.dkr`, `sts`, `logs`, `monitoring`, `eks`, `eks-auth`(Pod Identity), `elasticloadbalancing` / gateway: `s3` (ECR 이미지 레이어)
addon 이미지는 AWS 리전 ECR에서 받으므로 인터넷이 없어도 설치됩니다.
