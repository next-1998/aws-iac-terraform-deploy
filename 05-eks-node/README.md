# 05-eks-node — EKS 노드·addon

04-eks 클러스터에 노드그룹, 나머지 addon, Pod·노드 로그를 붙입니다. state 하나. (2026-12-03 04-eks에서 분리: 노드·addon 변경이 클러스터 state를 건드리지 않게)

| 폴더 | 리소스 |
|---|---|
| `deployment/eks-node-common` | 노드그룹 서브넷 결정, Pod·노드·Container Insights 로그 그룹 |
| `deployment/eks-pod-roles` | addon Pod Identity 역할 `<np>-role-pod<역할 키>-01` |
| `deployment/eks-nodegroup` | 노드그룹마다 노드 역할 `<np>-role-ng<키>-01`, SG `<np>-sg-ng<키>-01`, launch template `<np>-lt-ng<키>-01`, 노드그룹 `<np>-ng-<키>-01` |
| `deployment/eks-addons` | 나머지 addon, Network Flow Monitor, EKS 관리 서버 kubeconfig |

읽는 값: `/iac/<site>/04-eks/cluster`, `/iac/<site>/01-network/*`, `/iac/<site>/03-compute/ec2`(eksadm), `/iac/<site>/03-opensearch/opensearch`(`eks_logs_to_opensearch`일 때), `/iac/_account/00-bootstrap/kms`(logs, ebs 키)
결과: `/iac/<site>/05-eks-node/nodes` (노드그룹, 배치, addon 버전(base 포함), 로그 그룹, Pod Identity 역할(`cni` 포함), kubeconfig) → 06-eks-pod

배포 순서: **04-eks → 05-eks-node**. 04-eks 값이 없으면 `ParameterNotFound`로 plan 실패. 노드그룹이 하나도 없으면 아무것도 만들지 않음.
삭제는 반대 순서 (05-eks-node destroy → 04-eks destroy).

## 설정

| 무엇 | 어디 |
|---|---|
| 노드그룹 | tfvars `eks_node_groups` 또는 `src/node_groups.csv` (한 노드그룹은 한 곳에만. 둘을 합쳐 씀) |
| addon 켜기·끄기·버전 | `src/addons.csv` (base addon 3개는 넣지 않음 → 04-eks) |
| addon 설정 JSON | tfvars `eks_addon_configs` (addon 이름 → JSON, `aws eks describe-addon-configuration` 스키마) |
| Pod 로그 namespace·보관 | `eks_log_namespaces`, `eks_log_retention_days` (기본 14) |
| OpenSearch 전송 | `eks_logs_to_opensearch`, `eks_opensearch_namespaces` |

CSV 열 설명은 [src/README.md](src/README.md). 잘못된 행은 줄 번호와 이유를 보여 주고 plan에서 막습니다.

## 노드그룹

**managed node group + launch template 전용.**

| 항목 | 값 |
|---|---|
| 서브넷 | 1) 태그 `Use-eks-<노드그룹>` = true (Tier = private) 서브넷이 AZ마다 있으면 그것 (routable 배치: 01-network `purpose_subnets`에 `use = ["eks-<노드그룹>"]`) 2) 없으면 04-eks가 만든 내부 대역 칸 서브넷 (`slot`) 3) 둘 다 없으면 plan 에러 |
| 칸 (`slot`) | `mgmt` /24, `svc1`~`svc3` /23 (AZ마다). 같은 칸 노드그룹은 서브넷을 같이 씀 |
| AMI | `ami_id`(custom, 고객 보안 이미지)가 **최우선**: launch template에 AMI + nodeadm user_data(코드가 만듦). 없으면 EKS 최적화 AL2023의 그 클러스터 버전 최신 release → **AWS가 새 AMI를 내면 다음 apply 때 노드 순차 교체**. 교체를 막으려면 `ami_id`를 정함 |
| SG | 노드에 [EKS 클러스터 SG, 노드그룹 SG]. 노드그룹 SG 규칙은 `deployment/eks-nodegroup/src/<노드그룹>.sg_rules.csv` (sg: `node`, 대상 `sg:cluster` 가능) |
| 디스크 | gp3, ebs 키 암호화, 노드와 함께 삭제 |
| IMDS | IMDSv2 필수, hop limit 기본 **2** (Pod가 노드 역할 사용 가능). 1이면 Pod는 Pod Identity·IRSA로만 권한 (보안 강화) |
| 노드 역할 | AmazonEKSWorkerNodePolicy, ECR 읽기, SSM, CloudWatch Agent (EC2 공통 필수) + 로그 그룹 생성 거부. VPC CNI 권한은 노드 역할에 없음 (vpc-cni Pod Identity, 04-eks) |
| 노드 수 검사 | `max_size` × 노드당 최대 IP(ENI 수 × ENI당 IP, VPC CNI 최악) ≤ 서브넷 IP 합. 넘으면 plan 에러 ("최대 N대") |
| 자동 복구 | node repair 켬 (eks-node-monitoring-agent와 같이) |
| mgmt 칸 | 노드그룹 중 하나는 `slot = "mgmt"` (시스템 Pod·관리용 addon) |

## 관리·서비스 노드 배치 (`placement.tf`)

| 항목 | 값 |
|---|---|
| 역할 라벨 (자동) | `iac/role = mgmt` (mgmt 칸) / `iac/role = svc` (svc1~3 칸). 사이트 `labels`와 합치고 코드 값 우선 |
| 분리 판단 | mgmt + svc 노드그룹이 **함께** 있으면 분리 (`placement.separated = true`), mgmt만 있으면 같은 노드 공유 (아무것도 안 함) |
| 관리 노드 taint (분리일 때 자동) | `CriticalAddonsOnly=true:NoSchedule` (같은 key 사이트 taint 대체). 서비스 노드는 자동 taint 없음 (서비스별 전용 노드가 필요하면 사이트 `taints`) |
| 관리용 addon (Deployment) | catalog `pin` 위치에 nodeSelector `iac/role = mgmt` + toleration을 코드가 넣음 (사이트 `eks_addon_configs`의 같은 위치와 합침). DaemonSet은 넣지 않음 |
| 계약 | `nodes.placement` (separated, label_key, mgmt_selector, svc_selector, mgmt_tolerations, mgmt_taint), `nodes.node_groups.<키>.{slot, role, labels, taints}` → 06-eks-pod(관리용: selector + toleration), 07-eks-app(서비스용: selector만) |

- custom AMI 노드그룹은 라벨·taint가 nodeadm에 들어가므로 바뀌면 노드 순차 교체
- ⚠️ 실계정 확인 필요: addon별 pin 키 위치, DaemonSet(eks-node-monitoring-agent, NFM agent, CloudWatch agent)이 관리 노드 taint를 허용해 뜨는지

## addon

**켜기·끄기·버전: `src/addons.csv`** (`no, name, enabled, version, memo`). 버전을 비우면 클러스터 버전의 EKS 기본 버전 (AWS가 기본 버전을 바꾸면 apply 때 따라감).
권한(Pod Identity 역할)과 설치 순서는 코드가 addon 이름으로 정합니다 (`addons.tf`). vpc-cni, kube-proxy, eks-pod-identity-agent는 04-eks (이 CSV에 넣으면 plan 에러).

| addon | 기본 | 순서 | Pod Identity 역할 키 (정책) |
|---|---|---|---|
| coredns | 필수 | 노드 후 | - |
| aws-ebs-csi-driver | 켬 | 노드 후 | `ebscsi` (AmazonEBSCSIDriverPolicyV2 + ebs 키 사용) |
| aws-efs-csi-driver | 켬 | 노드 후 | `efscsi` (AmazonEFSCSIDriverPolicy), `efsnode` (AmazonElasticFileSystemsUtils) |
| amazon-cloudwatch-observability | 켬 | 노드 후 | `cwagent` (CloudWatchAgentServerPolicy). **지표만** (containerLogs 끔, 코드 강제). **Application Signals 끔** (코드 기본값: 켜면 모든 Pod에 계측 에이전트 자동 주입. 필요하면 `eks_addon_configs`로 켬) |
| eks-node-monitoring-agent, metrics-server, kube-state-metrics, cert-manager | 켬 | 노드 후 | - |
| adot | 끔 | cert-manager 뒤 | `adotprom`, `adototlp`, `adotlogs`. **이미지가 ECR Public(인터넷)** → 인터넷 없는 VPC(`enable_public = false`)에서 켜면 plan 에러 |
| aws-network-flow-monitoring-agent | 켬 | 노드 후 | `nfm`. 켜면 Network Flow Monitor 범위·VPC 모니터도 만듦 (감시 대상별 과금) |
| fluent-bit | 켬 | 노드 후 | `fluentbit` (미리 만든 Pod·노드 로그 그룹에 쓰기만) |
| aws-mountpoint-s3-csi-driver | 끔 | | `s3csi` (정책 없음 → `eks_addon_policy_arns.s3csi`에 버킷 권한) |
| aws-fsx-csi-driver | 끔 | | `fsxcsi` (AmazonFSxFullAccess) |
| aws-ec2-local-instance-store-csi-driver, snapshot-controller, aws-secrets-store-csi-driver-provider, aws-guardduty-agent, prometheus-node-exporter | 끔 | | - |
| aws-privateca-connector-for-kubernetes | 끔 | | `pca` (Private CA 필요) |
| external-dns | 끔 | | `extdns` (01-network private zone 레코드만) |

- 필수 addon을 끄거나, adot를 켜고 cert-manager를 끄면 plan 에러
- AWS Load Balancer Controller는 addon이 아니라 06-eks-pod에서 helm으로 설치 (보류 중)
- 설정 합치는 순서: 코드 기본값 → `eks_addon_configs` → 배치(nodeSelector·toleration) → 코드 강제값(fluent-bit config·tolerations, cloudwatch-observability containerLogs). 최상위 키 단위로 덮어씀

## 로그

| 로그 | CloudWatch 로그 그룹 (Terraform이 미리 만듦, logs 키, `eks_log_retention_days`) | 수집 |
|---|---|---|
| Container Insights 지표 | `/aws/containerinsights/<클러스터>/performance` | cloudwatch-observability |
| Pod (namespace별) | `/<VPC>/eks/<클러스터>/pod/<namespace>` (`eks_log_namespaces`) | fluent-bit |
| Pod (그 밖) | `/<VPC>/eks/<클러스터>/pod/_others` (kube-system 등 목록에 없는 namespace) | fluent-bit |
| 노드 | `/<VPC>/eks/<클러스터>/node` (kubelet, containerd) | fluent-bit |

컨트롤 플레인 로그는 04-eks.

- S3 보관은 00-bootstrap 계정 구독 (`<VPC>/eks/…`, `<VPC>/containerinsights/…`)
- fluent-bit: 로그 스트림 `<pod>.<container>`, 디스크 버퍼(출력이 막혀도 유실 줄임), taint 노드에도 뜸, 로그 그룹 자동 생성 끔
- namespace를 목록에 추가하고 apply하면 그 다음 로그부터 새 그룹으로 감 (그 전 로그는 `_others`)
- **OpenSearch 전송 (선택)**: `eks_logs_to_opensearch = true`면 fluent-bit에 `opensearch` 출력을 추가합니다 (03-opensearch 먼저 배포).
  - Pod 로그만 (`eks_opensearch_namespaces`, 비우면 모든 Pod). 노드 로그는 보내지 않음
  - Serverless SigV4(`aoss`). 설정 기본값은 homenic `aws-for-fluent-bit` 기준 (`03-opensearch/README.md` 6장)
  - 인덱스는 namespace별 (CloudWatch 로그 그룹과 같은 기준):
    - `eks_log_namespaces`의 namespace → `<클러스터 이름>-<namespace>-YYYY-MM-DD`
    - 나머지 → `<클러스터 이름>-_others-YYYY-MM-DD`
    - 이유: OpenSearch는 인덱스 안에서 필드 이름마다 형식이 하나라, 앱끼리 같은 필드를 다른 형식으로 쓰면 뒤에 온 로그가 거부됨 (실계정 확인, `03-opensearch/README.md` 10장)
  - 앱 JSON 로그 필드는 `log_processed.<필드>` 아래에 들어감 (`Merge_Log_Key`, CloudWatch도 같음). 앱의 `@timestamp` 등이 시스템 필드를 덮어쓰지 않음
  - ⚠️ 남은 제약 (운영 시 주의):
    - 같은 namespace 안, `_others` 안에서는 형식 충돌이 남음 → 거부된 로그는 OpenSearch에서만 빠짐 (CloudWatch에는 남음, fluent-bit 로그에 `mapper_parsing_exception`). 앱 로그 필드 형식 규약으로 관리
    - 인덱스 수 = (namespace 수 + 1) × 보관 일수. 보관을 길게 잡고 namespace가 많으면 Serverless 컬렉션 인덱스 한도 확인
    - Dashboards 인덱스 패턴을 `<클러스터 이름>-*`로 넓게 잡으면 인덱스마다 형식이 다른 필드는 "conflict"로 표시되어 집계·시각화에 못 씀 (검색은 됨) → namespace별 패턴 사용
    - Logs Insights 쿼리·메트릭 필터도 `log_processed.<필드>` 경로를 써야 함
  - CloudWatch 출력과 독립: OpenSearch가 막혀도 CloudWatch → S3 보관은 계속
  - 권한: fluentbit Pod Identity 역할에 IAM `aoss:APIAccessAll` + 이 단계가 만드는 data access 정책 `<접두어>-os-eks<클러스터 키>` (인덱스 `<클러스터 이름>-*` 쓰기만)
  - 추가 VPC endpoint·SG 불필요 (03-opensearch가 01-network VPC endpoint 서브넷·공용 SG에 endpoint를 둠, 노드는 EKS 클러스터 SG로 나감)

## EKS 관리 서버 (eksadm) kubeconfig

- 03-compute contract `ec2.eksadm`을 읽음. 없으면 경고만 (kubeconfig 없음)
- SSM 연결 `<np>-ssa-eksadmkube-01`이 `/etc/iac/kube/config` + `/etc/profile.d/iac-kubeconfig.sh` → 모든 사용자가 바로 `kubectl` (토큰은 인스턴스 역할로 `aws eks get-token`)
- API 443 허용·관리자 등록은 04-eks

## 이미 배포된 사이트 이전 (분리 전 04-eks state)

분리 전 04-eks state에 있던 노드 쪽 리소스(노드그룹, addon, Pod 역할, 로그 그룹)는 05-eks-node로 옮겨야 합니다 (04-eks `removed` 블록으로 state에서만 빼고, 05-eks-node `import` 블록으로 가져옴). 지금은 테스트 계정뿐이고 지운 상태라 절차는 실제 배포 사이트가 생길 때 작성합니다.
