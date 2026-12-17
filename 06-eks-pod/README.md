# 06-eks-pod — 관리용 Pod (설계 초안)

> **상태**: **설계 (2026-12-10 반영: 구성요소 전부 선택형, 노드 확장 택1, 이미지 경로 규칙)** + EKS 접속 골격 (2026-12-04). 기반 구성요소 **구현함 (2026-12-10, mock 테스트만, 실계정 검증 전 → 8장)**, Istio·Kyverno·KEDA **구현함 (2026-12-13, mock 테스트만 → 9·10·11장)**. 나머지 구성요소는 6장 순서대로. 서비스용 Pod는 [07-eks-app](../07-eks-app/README.md)에서 다룹니다. **실계정 검증 2026-12-14 → 12장** (발견 문제 1·2·4 수정 → 2026-12-14 실계정 재확인 통과, 새로 찾은 6·7 수정함).

## 0. EKS 접속 (06·07 공용, 코드 있음)

`eks_pod_enabled = true`(07은 `eks_app_enabled`)면 04-eks·05-eks-node 계약을 읽어 kubernetes/helm provider를 연결하고, plan 때 API 서버 버전을 읽어 접속을 확인합니다 (출력 `cluster.server_version`). 기본값 false는 아무것도 읽지 않음.

| 항목 | 값 |
|---|---|
| 공용 모듈 | `deployment/eks-k8s-access` (리소스 없음): 접속 값(`connection`), 배치 값(`placement.mgmt`·`placement.svc`), 계약 오류(`errors`) |
| provider | kubernetes 3.6.0, helm 3.3.0 (단계 `versions.tf`. 모듈은 provider를 넘겨줄 수 없어 단계마다 같은 블록) |
| 주소·CA | `/iac/<site>/04-eks/cluster`의 `endpoint`, `certificate_authority` |
| 토큰 | 실행 자격 증명으로 `aws eks get-token --cluster-name <클러스터> --region <리전>` (실행 서버에 AWS CLI 필요). `eks_exec_role_arn`을 넣으면 `--role-arn`으로 그 역할을 assume |
| 배치 | `/iac/<site>/05-eks-node/nodes`의 `placement` → 관리용 `mgmt`(nodeSelector + toleration), 서비스용 `svc`(nodeSelector). 관리 노드가 따로 없으면 빈 값 |
| 막는 경우 | 04-eks 계약에 주소·CA가 없음, 05-eks-node 계약이 다른 클러스터 값, `eks_exec_role_arn` 형식 오류 → plan 에러 (출력 `cluster` precondition) |

### 실행 위치 (사용자 결정, 2026-12-04: 두 방식 모두 같은 코드. 모드 스위치 없음)

EKS API가 private 전용이라 Terraform 실행 서버가 EKS 주소에 닿아야 합니다.

| 준비물 | ① eksadm에서 실행 (VPC 안, 지금 쓰는 방식) | ② VPC 밖 실행 서버 (DevOps 계정 runner 등, TGW) — **문서만, 나중에** |
|---|---|---|
| Terraform·AWS CLI | eksadm(04-eks가 클러스터와 함께 만듦)에 terraform 설치 필요 (**아직 없음**: 04-eks eksadm 도구 목록에 terraform + provider 미러 추가 예정). AWS CLI는 있음 | runner가 가짐 |
| API 443 허용 | 04-eks가 eksadm SG 허용 (됨) | 04-eks `deployment/eks-common/src/sg_rules.csv` (sg: `cluster`)에 runner 대역 (됨) |
| 클러스터 관리자 | eksadm 역할 자동 등록 (됨) | runner 역할을 04-eks `admin_role_arns`에 (됨), 또는 등록된 역할을 `eks_exec_role_arn`으로 assume |
| EKS 주소 DNS | 필요 없음 (VPC 안) | **구현함 (2026-12-15, 실계정 확인 전)**: 서비스 01-network `resolver_inbound` (Resolver inbound, 태그 `Use-rslvin` 서브넷 → 없으면 transit) + DevOps cicd 01-network `dns_forwards` (outbound endpoint + 전달 규칙: 클러스터 endpoint 이름 → inbound IP) |
| 컨트롤 플레인 서브넷 | 내부 대역이어도 됨 | **routable이어야 함** (내부 대역 100.64는 TGW로 닿지 않음): 01-network `purpose_subnets` `use = ["ekscp"]` 서브넷 (빈 IP 6개 이상, 전용 /28 권장) → 04-eks가 태그 `Use-ekscp`로 고름 (계약 `cluster.control_plane_source = "ekscp"`) |
| AWS 자격 증명 | eksadm 인스턴스 역할 (06·07 state 버킷·Parameter Store 읽기 권한 필요) | runner가 서비스 계정 역할을 assume (다른 단계와 같은 방식) |

- 04-eks는 **04-eks를 apply한 주체**도 관리자로 등록합니다. 06·07을 다른 주체로 돌리면 그 주체가 위 방법 중 하나로 관리자여야 합니다.

> **2026-12-14 사용자 결정: 06·07 실행 위치는 VPC 밖** (실계정 검증에서 폐쇄망 eksadm은 IAM endpoint가 없어 06의 IAM 역할 생성이 실패함, 12장)
> - **한 환경 배포 (GitLab 없음): 작업자 PC**. AWS API(IAM 포함)는 PC 인터넷으로. EKS 비공개 endpoint는 고객 VPN·전용선 + DNS가 있으면 그 경로, 없으면 **SSM 포트 포워딩**(eksadm 경유, 2026-12-14 확인): `aws ssm start-session --target <eksadm ID> --document-name AWS-StartPortForwardingSessionToRemoteHost --parameters host=<EKS 주소 이름>,portNumber=443,localPortNumber=443` + hosts에 `127.0.0.1 <EKS 주소 이름>` (로컬 443은 관리자 권한). PC 역할(04-eks를 apply한 주체면 자동)이 클러스터 관리자, PC에 AWS CLI·session-manager-plugin
> - **GitLab 환경 구성 후: GitLab Runner**(cicd 03-runner). IAM은 `egress.proxy`(폐쇄망)·NAT. 남은 준비물: EKS 주소 DNS(2026-12-15 구현: 서비스 `resolver_inbound` + DevOps `dns_forwards`), 컨트롤 플레인 routable 서브넷(`Use-ekscp`), Runner → 서비스 VPC 경로(TGW, 서로의 `corp_cidrs`), cluster SG 443에 Runner 대역, Runner 역할 관리자 등록(`admin_role_arns` 또는 `eks_exec_role_arn`), job 이미지에 AWS CLI·kubernetes·helm provider mirror
> - ①(eksadm)은 06이 IAM 역할을 만들지 않는 구성·확인용으로만

## 1. 한눈에 보기

EKS 위에 **관리용(플랫폼) Pod**를 배포하는 단계입니다. 서비스(업무) 워크로드가 기대는 기반을 깔아 둡니다.

| 구분 | 단계 | 예시 |
|---|---|---|
| **관리용** | **06-eks-pod** (이 단계) | AWS Load Balancer Controller, 기본 StorageClass, IngressClass, 운영 도구 |
| 서비스용 | 07-eks-app | 고객 애플리케이션 워크로드 |

- kubernetes/helm provider가 클러스터 정보를 필요로 하므로 04-eks·05-eks-node와 state를 분리합니다.
- 서비스용은 관리용이 깔아 둔 것(LB Controller, IngressClass, StorageClass)에 의존 → **번호 원칙에 따라 06**으로 분리합니다 (사용자 결정).
- addon(vpc-cni, coredns, EBS·EFS CSI, fluent-bit 등)은 이미 04-eks·05-eks-node에 있습니다. 여기서는 addon이 아닌 것만 다룹니다.

## 2. 노드 배치 원칙 (사용자 결정)

**관리 노드가 따로 있으면 강제로 분리하고, 없으면 같은 노드를 씁니다.**

| 클러스터 구성 (05-eks-node 노드그룹) | 관리용 Pod (06-eks-pod) | 서비스용 Pod (07-eks-app) |
|---|---|---|
| mgmt 칸 노드그룹 + svc 칸 노드그룹 | mgmt 노드에만 (`nodeSelector`) | svc 노드에만 (`nodeSelector`) |
| mgmt 칸 노드그룹만 | 같은 노드 공유 (배치 지정 없음) | 같은 노드 공유 (배치 지정 없음) |

- "관리 노드가 따로 있다" = 05-eks-node에 `slot = "mgmt"` 노드그룹과 `slot = "svc1~3"` 노드그룹이 **함께** 있을 때 (mgmt 칸 노드그룹은 05-eks-node에서 필수)
- 판단은 코드가 05-eks-node 계약 값으로 자동으로 함 → 사이트가 따로 정하지 않음

### EKS 보완 (완료, 2026-12-03 — 지금은 `05-eks-node/placement.tf`)

| 항목 | 내용 |
|---|---|
| 노드 라벨 자동 부여 | 칸에 따라 `iac/role = mgmt` (mgmt 칸) / `iac/role = svc` (svc1~3 칸). 사이트 `labels`와 합침 (코드 값 우선) |
| 계약 값 추가 | `node_groups.<키>`에 `slot`, `role`, `labels`, `taints` / 클러스터에 `placement = { separated (true 또는 false), label_key, mgmt_selector, svc_selector }` |

- taint는 자동으로 붙이지 않습니다. 관리·서비스 Pod 모두 `nodeSelector`로 자기 자리를 지정하므로 분리가 됩니다. (mgmt 노드에 taint를 걸면 EKS addon마다 toleration을 넣어야 해서 범위가 커짐 → 필요 시 별도 결정)

## 3. 이 단계가 만드는 것 (사용자 결정 2026-12-04: **모두 제공, 전부 선택형** → 2026-12-14: **LB Controller만 필수**)

**설치 주체와 실행 위치를 나눕니다.** 플랫폼 구성요소는 모두 06-eks-pod가 설치하지만, **서비스 트래픽이 Pod를 지나가는 것(데이터 플레인)은 svc 노드**에 둡니다. 관리 노드가 따로 없으면 모두 같은 노드입니다.

구성요소마다 tfvars 스위치가 있고 **기본은 모두 꺼짐**입니다. 사이트가 필요한 것만 켭니다. 예외: **LB Controller는 필수** (06을 켜면 항상 설치, 다른 Helm 릴리스는 `depends_on`으로 그 다음에 설치 — LB Controller webhook이 모든 Service 생성에 걸리기 때문, 12장 문제 6).

| 묶음 | 구성요소 | 하는 일 | 실행 위치 (분리 시) | AWS 권한 (Pod Identity) |
|---|---|---|---|---|
| **기반** | 기본 StorageClass (gp3) | ebs 키 암호화, `WaitForFirstConsumer`. 지금 클러스터에 기본 StorageClass 없음 | - (리소스만) | - |
| | EFS StorageClass | 02-efs 파일 시스템으로 동적 프로비저닝 (05-eks-node efs-csi addon 필요) | - | - |
| | **AWS Load Balancer Controller** + IngressClass `alb` | ALB·NLB 생성, 대상 = Pod IP | mgmt | 있음 (LB 생성) |
| | PriorityClass, namespace 기본값 | 관리용 Pod 우선순위, Pod Security 기본 수준 | - | - |
| **노드 확장** (택1, 기본 없음) | Cluster Autoscaler | 05-eks-node managed 노드그룹 크기 조정 | mgmt | 있음 (ASG) |
| | Karpenter | svc 노드를 직접 띄움 (아래 "노드 확장") | mgmt | 있음 (EC2·SQS) |
| **L7 입구** (사용자 결정: ALB만 기본 / Istio 선택) | Istio istiod | 메시 컨트롤 플레인 | mgmt | - |
| | Istio ingress gateway | 메시 입구, 앞단 NLB | **svc** (트래픽이 지나감) | - |
| **운영** | Kyverno | 규칙 강제 (이미지 출처, 리소스 한도 등) | mgmt | - |
| | KEDA | 이벤트 기반 Pod 확장 | mgmt | 이벤트 소스에 따라 |
| | External Secrets | Secrets Manager·Parameter Store → k8s Secret | mgmt | 있음 (읽기) |
| | Prometheus (AMP로 전송) + Grafana | 지표 수집·대시보드 | mgmt | 있음 (AMP 쓰기) |
| 보류 | Argo CD | CI/CD 설계 때 결정 (AWS 관리형 EKS Capability for Argo CD 우선 검토: Identity Center 필수, 시간당 과금) | - | - |

- 데이터 플레인을 mgmt 노드에 두면 서비스 트래픽이 관리 도구에 영향을 주고 mgmt 노드를 서비스 기준으로 키워야 함 → svc 노드에 둠
- Pod Identity 역할은 이 단계가 만듭니다 (이름 `<np>-role-pod<역할 키>-01`, 05-eks-node `eks-pod-roles`와 같은 규칙)
- NGINX Ingress는 만들지 않음 (나중에 추가할 때 데이터 플레인 = svc)

### 노드 확장 (Cluster Autoscaler / Karpenter, 택1)

| | Cluster Autoscaler | Karpenter |
|---|---|---|
| 대상 | 05-eks-node managed 노드그룹 (min~max 안에서) | **svc 노드만** (mgmt는 managed 노드그룹 고정) |
| 노드 정의 | 05-eks-node CSV 그대로 | NodePool·EC2NodeClass: 05 칸 규칙(서브넷 칸, 라벨 `iac/role = svc`, taint, AMI 규칙)을 이 단계가 반영 |
| 추가로 필요한 것 | IAM 역할 | 중단 알림 SQS + EventBridge 규칙, 노드 역할·access entry, 인스턴스 프로필 |
| 장점 | 단순, 노드그룹 그대로 | 빠름, 인스턴스 종류를 고름, 빈 노드 정리 |

- 사이트 입력 `node_autoscaler` 하나로 고름 (null | "cluster-autoscaler" | "karpenter") → 둘을 같이 켤 수 없음. Karpenter를 고르면 svc 노드그룹은 05-eks-node에서 줄이거나 빼는 것을 권장
- Cluster Autoscaler를 쓰면 노드 수(desired)는 Autoscaler가 정함 → module repo node-group이 `desired_size` 변경을 무시함 (2026-12-10). 05 CSV의 desired는 처음 만들 때만, min·max는 계속 반영

## 4. 이미지·차트 반입 (폐쇄망)

**이미지 경로 규칙은 cicd repo `02-registry`와 같습니다** (pull-through cache 경로와 맞춤). 반입 방법이 바뀌어도 코드는 그대로입니다.

| 경로 | 용도 | 예 |
|---|---|---|
| `<레지스트리>/ecr-public/…` | public.ecr.aws 이미지 | `ecr-public/eks/aws-load-balancer-controller:v2.x` |
| `<레지스트리>/k8s/…` | registry.k8s.io 이미지 | `k8s/autoscaling/cluster-autoscaler:v1.x` |
| `<레지스트리>/quay/…`, `docker-hub/…` | 그 밖의 공개 이미지 | `quay/jetstack/...` |
| `<레지스트리>/ghcr/…` | ghcr.io 이미지 (2026-12-13 추가) | `ghcr/kyverno/kyverno:v1.20.0` |

- `<레지스트리>`: tfvars `image_registry`. **CI/CD를 구성한 사이트(`deploy_mode` with_cicd·service)는 DevOps 중앙 ECR** (cicd 02-registry `url_prefix`, 서비스 계정은 교차 계정 pull), **CI/CD가 없는 standalone은 자기 계정 ECR** `<계정>.dkr.ecr.<리전>.amazonaws.com/<접두어>` (사용자 결정 2026-12-17). **07 앱은 따라가지 않고 각 계정 ECR `svc/`** (07 README 3장). 같은 리전 ECR이면 같은 계정·다른 계정 모두 plan에서 이미지 유무를 확인
- 반입 방법 (어느 것이든 같은 경로)
  1. **수동 (지금)**: 인터넷이 되는 곳에서 `skopeo copy`로 반입
  2. pull-through cache: ECR이 외부에서 받아 옴 (VPC는 폐쇄망 그대로, 고객 협의)
  3. DevOps 중앙 ECR (cicd repo 02-registry): 교차 계정 pull — **멀티 계정은 Control Tower 단계에서** (2026-12-10)
- 이 단계는 **켠 구성요소에 필요한 이미지 목록을 출력**하고, 저장소에 없는 이미지가 있으면 plan을 막습니다 (확인 방법은 구현 때: 같은 계정이면 ECR 조회)
- **Helm 차트**: ECR(OCI, `<레지스트리>/charts/<차트>`) 또는 repo 안 `.tgz` 중 선택 (정할 것 4)

## 5. 정할 것

| # | 항목 | 상태 |
|---|---|---|
| 1 | 서비스 단계 이름 | 정함: `07-eks-app` |
| 2 | 노드 라벨 키 | 정함: `iac/role` (값 `mgmt` / `svc`) |
| 3 | 관리용 구성 범위 | **정함 (2026-12-04): 3장 전부 제공, 전부 선택형 (기본 꺼짐)** |
| 4 | Helm 차트 반입 | 정함 (2026-12-10): ECR OCI `charts/<차트>` 기본 + `charts/<차트>-<버전>.tgz` 선택 (`chart_source`) |
| 5 | Terraform 실행 위치 | 정함: 같은 코드로 eksadm(지금) 또는 VPC 밖 실행 서버(TGW, 나중에) → 0장 |
| 6 | L7 입구 | 정함: 사이트별 **ALB만**(기본) 또는 **Istio** |
| 7 | 데이터 플레인 전용 노드 | 기본 svc 노드. 트래픽이 크면 ingress 전용 노드그룹 옵션 |
| 8 | 노드 확장 | 정함: Cluster Autoscaler / Karpenter 둘 다 제공, 택1, 기본 없음. Karpenter는 svc 노드만 (2026-12-10) |
| 9 | 이미지 레지스트리 입력 | 정함 (2026-12-10): tfvars `image_registry` 하나, 경로 규칙은 4장 고정 |

## 6. 구현 순서 (제안)

1. **기반** — **구현함 (2026-12-10, 8장)**: StorageClass(gp3·EFS), LB Controller + IngressClass, PriorityClass·namespace 기본값, 이미지 경로 규칙·필요 이미지 목록·없는 이미지 검사
2. **노드 확장** — Cluster Autoscaler·Karpenter **구현함 (2026-12-10, 8장)**
3. 07-eks-app 이미지 앱
4. 나머지 선택형: Istio **구현함 (2026-12-13, 9장)**, Kyverno **구현함 (2026-12-13, 10장)**, KEDA **구현함 (2026-12-13, 11장)**, External Secrets, Prometheus·Grafana

- 읽는 값: `/iac/<site>/04-eks/cluster` (주소, CA, OIDC), `/iac/<site>/05-eks-node/nodes` (노드그룹, 배치, Pod Identity 역할)
- 결과: `/iac/<site>/06-eks-pod/platform` (StorageClass 이름, IngressClass 이름, 켠 구성요소, 배치 값) → 07-eks-app이 읽음

## 7. 배포 순서

04-eks → 05-eks-node → **06-eks-pod** → 07-eks-app

## 8. 구현한 기반 구성요소 (2026-12-10, mock 테스트 21개 통과, 실계정 검증 전)

코드: 단계 `platform.tf`(입력 검사·이미지 목록·계약) + `deployment/ecr-image-check`(같은 계정 ECR에 이미지·차트 태그가 있는지 조회, 07-eks-app과 같이 씀) + `deployment/eks-platform`(Kubernetes 리소스·Helm) + `deployment/eks-pod-roles` 템플릿 `lbc`.

| 입력 (`terraform.tfvars`) | 만드는 것 | 필요한 것 (없으면 plan 막음) |
|---|---|---|
| `storage_classes.gp3` | StorageClass `gp3` (기본 표시, ebs 키 암호화, `WaitForFirstConsumer`, 볼륨 확장 허용) | 05-eks-node `aws-ebs-csi-driver`, 00-bootstrap ebs 키 |
| `storage_classes.efs` | StorageClass `efs` (액세스 포인트 동적 프로비저닝) | 05-eks-node `aws-efs-csi-driver`, 02-efs 파일 시스템 (여러 개면 `file_system`) |
| `lb_controller` (**필수**, 06을 켜면 항상. 2026-12-14 사용자 결정) | Pod Identity 역할 `<np>-role-podlbc-01`(공식 정책 v3.7.1) + 연결, Helm `aws-load-balancer-controller`(kube-system, 2개, mgmt 배치), IngressClass `alb`(기본 표시) | `image_registry`, 이미지·차트 반입 |
| `node_autoscaler = "cluster-autoscaler"` + `cluster_autoscaler` | Pod Identity 역할 `<np>-role-podca-01`(이 클러스터 ASG만 크기 조정) + 연결, Helm `cluster-autoscaler` 9.61.0 (이미지 v1.37.0, mgmt 배치, least-waste, 비슷한 노드그룹 균형) | `image_registry`, 이미지·차트 반입, 폐쇄망 endpoint `autoscaling`, 이미지 minor = 클러스터 minor |
| `node_autoscaler = "karpenter"` + `karpenter` | 아래 "Karpenter" | `image_registry`, 이미지·차트 반입, 폐쇄망 endpoint `sqs`·`ssm`, 04-eks 칸 서브넷, AMI, 00-bootstrap ebs 키, 관리 노드(mgmt) 분리 |
| `priority_classes` | `iac-platform`(1000000, 06 구성요소가 씀), `iac-service-high`(100000) | - |
| `pod_security` | 지정한 namespace에 Pod Security 라벨 (enforce baseline, warn·audit restricted) | 시스템 namespace는 거부 |

- 계약 `/iac/<site>/06-eks-pod/platform`: StorageClass 이름·기본값, IngressClass, LB Controller 버전, PriorityClass, Pod Security 수준, `image_registry`, 배치 값 → 07-eks-app
- 출력 `images`: 켠 구성요소의 이미지·차트 목록 (반입 목록), `verified` = 같은 계정 ECR에서 확인했는지
- LB Controller 값: `vpcId`·`region`을 넣어 IMDS 없이 동작, Shield·WAF 끔(폐쇄망에 endpoint 없음), 대상 = Pod IP, 차트 기본 웹훅 인증서(cert-manager 불필요)

### Karpenter (svc 노드만)

- **mgmt 노드는 05-eks-node managed 노드그룹 그대로**, 컨트롤러는 mgmt 노드에서 실행 (관리 노드가 따로 없으면 plan 막음). svc 노드를 Karpenter가 띄움 → 05의 svc 노드그룹은 줄이거나 빼는 것을 권장 (남겨 두면 그 SG·AMI를 Karpenter 노드가 따름)
- Terraform이 미리 만드는 것 (IAM은 VPC endpoint가 없어 컨트롤러가 IAM을 만들지 않게 함)
  - 컨트롤러 Pod Identity 역할 `<np>-role-podkarpenter-01` (공식 정책 v1.15.4에서 인스턴스 프로필 생성·삭제 권한만 뺌)
  - 노드 역할 `<np>-role-kpnode-01` (05 노드그룹 역할과 같은 정책) + 인스턴스 프로필 `<np>-ipf-kpnode-01` + access entry (`EC2_LINUX`)
  - 중단 알림 SQS `<np>-sqs-karpenter-01` (보관 300초, SSE-SQS, HTTP 거부) + EventBridge 규칙 5개 `<np>-evb-rule-kp{health,spot,rebalance,state,capres}-01`
- 설치: Helm `karpenter` (kube-system, CRD 포함, 2개, `isolatedVPC` = 폐쇄망이면 true, 이미지 digest 비움) → Helm `karpenter-nodes` (repo 안 차트 `deployment/eks-platform/charts/karpenter-nodes`, 값은 Terraform이 만듦)
  - 노드 정의를 `kubernetes_manifest`로 만들지 않는 이유: CRD가 plan 때 없으면 plan이 실패
- EC2NodeClass·NodePool `svc` 값 (앞 단계 계약에서 정함)

| 항목 | 값 |
|---|---|
| 서브넷 | 04-eks 계약 `slot_subnet_ids[karpenter.slot]` (기본 `svc1`) |
| SG | 클러스터 SG + 같은 칸 05 노드그룹 SG |
| AMI | `ami_id` → `ami_alias`(`al2023@v<날짜>`, latest 금지) → 같은 칸 05 노드그룹의 custom AMI → 그 노드그룹 release_version 날짜. 못 정하면 plan 막음 |
| 루트 디스크 | gp3, 00-bootstrap ebs 키, `disk_size`(기본 50) |
| IMDS | hop limit `metadata_hop_limit`(기본 2), 토큰 필수 |
| 라벨·taint | 사용자 `labels` + `iac/role = svc`(코드 우선), `taints` |
| 조건 (`requirements`) | 기본: linux, 같은 칸 노드그룹 아키텍처(기본 amd64), on-demand, c·m·r 5세대 이상 |
| 한도·정리 | `limits` cpu 100·memory 400Gi, `expire_after` 720h, `WhenEmptyOrUnderutilized` 1m |

### 반입 (예: 인터넷 되는 PC → 같은 계정 ECR)

```bash
R=<계정>.dkr.ecr.ap-northeast-2.amazonaws.com/<접두어>
# 저장소는 미리 (ECR IMMUTABLE 권장): <접두어>/ecr-public/eks/aws-load-balancer-controller, <접두어>/charts/aws-load-balancer-controller
aws ecr get-login-password | skopeo login --username AWS --password-stdin ${R%%/*}
skopeo copy --all docker://public.ecr.aws/eks/aws-load-balancer-controller:v3.7.1 docker://$R/ecr-public/eks/aws-load-balancer-controller:v3.7.1

helm repo add eks https://aws.github.io/eks-charts && helm pull eks/aws-load-balancer-controller --version 3.7.1
aws ecr get-login-password | helm registry login --username AWS --password-stdin ${R%%/*}
helm push aws-load-balancer-controller-3.7.1.tgz oci://$R/charts
```

- `chart_source = "local"`이면 `.tgz`를 이 단계 `charts/`에 둡니다 (repo가 공개라 공개 차트만).

### 실계정에서 확인할 것

- ALB·NLB 서브넷 찾기: LB Controller는 태그 `kubernetes.io/role/internal-elb = 1`(내부)·`kubernetes.io/role/elb = 1`(공인)로 찾음. 01-network(network-base)가 edge·public 서브넷에 붙임 → 실제로 그 서브넷에 만들어지는지 확인
- HTTPS 리스너(ACM 인증서)를 쓰면 폐쇄망 endpoint `acm` 필요
- EKS가 만든 옛 StorageClass `gp2`가 기본 표시로 남아 있으면 기본이 둘 → 확인 후 정리
- `kubernetes_labels`(Pod Security)는 namespace가 먼저 있어야 함
- oci 차트 받기: Terraform 실행 서버에서 ECR(`ecr.api`·`ecr.dkr` endpoint)에 닿는지, 인증 토큰(12시간)
- Karpenter
  - 반입: `public.ecr.aws/karpenter/controller:1.15.4` → `ecr-public/karpenter/controller:1.15.4`, 차트 `oci://public.ecr.aws/karpenter/karpenter` 1.15.4 → `charts/karpenter`
  - 폐쇄망에서 IAM API(`iam:GetInstanceProfile`·`ListInstanceProfiles`)를 못 불러 로그 오류가 나는지 (미리 만든 프로필을 쓰므로 노드 생성에는 영향 없을 것으로 봄)
  - 노드가 뜨고 클러스터에 붙는지 (access entry, nodeadm), 라벨 `iac/role = svc`, 루트 디스크 ebs 키 암호화 (ebs 키 정책이 EC2 경유 사용을 허용)
  - 중단 알림: 스팟을 안 써도 상태 변경 이벤트가 큐에 들어오는지
  - 지울 때: `karpenter-nodes`가 먼저 지워져 Karpenter 노드가 정리되는지. 남으면 컨트롤러를 지우기 전에 `kubectl delete nodepool svc`
  - 클러스터 버전과 Karpenter 호환 표 (Karpenter 문서 "Compatibility")

## 9. Istio (2026-12-13 구현, mock 테스트 4개 추가 · 25개 통과, 실계정 검증 전)

사이트 L7 입구를 **Istio**로 고를 때 켭니다 (기본 L7 입구는 ALB = `lb_controller`). 코드: 단계 `platform.tf`(입력 검사·이미지 목록) + `deployment/eks-platform/istio.tf` + 차트 `deployment/eks-platform/charts/istio-mesh`.

### 사용자 결정 (2026-12-13)

| 항목 | 결정 |
|---|---|
| 데이터 플레인 | **sidecar + istio-cni**. 앱 Pod에 NET_ADMIN이 필요 없어 07 namespace Pod Security baseline을 통과 (ambient는 쓰지 않음) |
| gateway 앞단 | **NLB** (LB Controller, 대상 = Pod IP). L7은 gateway가 처리하므로 앞단은 TCP만. ALB는 WAF가 필요한 사이트가 생기면 선택형으로 추가 |
| 07 연동 | 06 계약을 보고 자동: 07 namespace에 `istio-injection=enabled`, 07 Ingress는 IngressClass `istio` (07 입력 추가 없음) |
| mTLS | 기본 PERMISSIVE (Istio 기본값), `istio.strict_mtls = true`면 메시 전체 STRICT |

### 만드는 것 (`istio.enabled = true`)

| 순서 | Helm 릴리스 (istio-system) | 배치 | 내용 |
|---|---|---|---|
| 1 | `istio-base` (차트 `base`) | - | CRD, namespace `istio-system` 생성 |
| 2 | `istio-cni` (차트 `cni`) | 모든 노드 (DaemonSet, 차트 기본 toleration) | AWS VPC CNI 뒤에 연결(chained), kube-system 제외 |
| 3 | `istiod` (차트 `istiod`) | mgmt | `istiod_replicas`(기본 2) 고정, `cni.enabled`, Kubernetes Ingress(`istio` 클래스)를 gateway가 받게 `meshConfig` 설정, 접근 로그 stdout |
| 4 | `istio-ingressgateway` (차트 `gateway`) | **svc** | `gateway.replicas`(기본 2)~`max_replicas`(5) HPA (05 addon `metrics-server`가 있을 때만, 없으면 개수 고정), PDB minAvailable 1 |
| - | NLB `<np>-nlb-istio-01` | - | LB Controller가 gateway Service 주석으로 만듦: `gateway.scheme`(기본 internal), 대상 Pod IP, 헬스 체크 15021 `/healthz/ready`, `common_tags` |
| - | IngressClass `istio` | - | 컨트롤러 `istio.io/ingress-controller` |
| - | `istio-mesh` (repo 안 차트) | - | `strict_mtls`일 때 PeerAuthentication `default` STRICT (istio-system = 메시 전체) |

- 설치 순서: LB Controller → base (`depends_on`) → cni → istiod → gateway (앞 릴리스의 namespace 값 참조). 지울 때는 반대라 gateway(NLB)가 LB Controller보다 먼저 지워짐
- 계약 `platform`: `ingress_class = "istio"` (gateway가 있으면), `istio = { version, inject_label, strict_mtls, gateway { service, namespace, scheme, nlb } }`
- `istio.gateway.enabled = false`면 메시만 (gateway·NLB·IngressClass 없음, 계약 ingress_class는 alb 그대로)

### 막는 경우 (plan 에러)

- 폐쇄망(01-network `enable_public = false`)에서 `gateway.scheme = "internet-facing"`
- `pod_security.namespaces`에 `istio-system` (istio-cni가 노드 권한으로 실행)
- NLB 이름 32자 초과, 이미지·차트가 레지스트리에 없음 (8장과 같음)

### 반입 (버전 1.32.1 예)

| 원본 | 레지스트리 경로 |
|---|---|
| `docker.io/istio/pilot:1.32.1` | `docker-hub/istio/pilot:1.32.1` |
| `docker.io/istio/proxyv2:1.32.1` | `docker-hub/istio/proxyv2:1.32.1` (sidecar·gateway) |
| `docker.io/istio/install-cni:1.32.1` | `docker-hub/istio/install-cni:1.32.1` |
| 차트 base·cni·istiod·gateway 1.32.1 (GitHub 릴리스 묶음 안 `manifests/charts`) | `charts/base`, `charts/cni`, `charts/istiod`, `charts/gateway` (태그 1.32.1) |

```bash
for i in pilot proxyv2 install-cni; do skopeo copy --all docker://docker.io/istio/$i:1.32.1 docker://$R/docker-hub/istio/$i:1.32.1; done
# 차트: 2026-12-14 확인 — helm 저장소 istio-release.storage.googleapis.com/charts는 403, OCI(gcr.io·registry.istio.io)는 1.30.x까지만
#   → GitHub 릴리스 묶음(공식 sha256 확인)에서 차트 폴더를 helm package
V=1.32.1; curl -LO https://github.com/istio/istio/releases/download/$V/istio-$V-linux-amd64.tar.gz{,.sha256} && sha256sum -c istio-$V-linux-amd64.tar.gz.sha256
tar xzf istio-$V-linux-amd64.tar.gz
for d in base istio-cni istio-control/istio-discovery gateway; do helm package istio-$V/manifests/charts/$d --version $V --app-version $V; done
for c in base cni istiod gateway; do helm push $c-$V.tgz oci://$R/charts; done   # 차트 이름: base, cni, istiod, gateway
```

- Istio 1.32 지원 Kubernetes: 1.33~1.37 (Istio 문서 "Supported Releases"). 클러스터를 올릴 때 Istio 버전도 확인

### 실계정에서 확인할 것

- istio-cni가 모든 노드(mgmt taint 포함)에 뜨는지, 앱 Pod가 `istio-validation` 초기 컨테이너를 통과하는지 (AWS VPC CNI chained)
- 새 노드(Karpenter·CA)에서 istio-cni가 준비되기 전에 앱 Pod가 뜨는 경쟁: 필요하면 노드 taint `cni.istio.io/not-ready` + istiod `taint.enabled` 검토
- NLB가 internal 서브넷(`kubernetes.io/role/internal-elb`)에 만들어지고 대상(Pod IP)이 healthy인지, 이름 `<np>-nlb-istio-01`
- 07 Ingress(`istio` 클래스)가 gateway로 라우팅되고 Ingress status에 NLB 주소가 나오는지
- sidecar 주입 후 Pod Security baseline 경고·거부가 없는지 (warn restricted 경고는 나올 수 있음)
- `strict_mtls`: sidecar 없는 Pod(관리용 등)에서 메시 Pod로 가는 호출이 막히는지
- 지울 때 NLB가 남지 않는지 (gateway → LB Controller 순서), istio CRD는 base 차트를 지우면 같이 지워짐

## 10. Kyverno (2026-12-13 구현, mock 테스트 3개 추가 · 28개 통과, 실계정 검증 전)

규칙 강제 엔진 + 기본 정책입니다. Pod Security(보안 수준)는 PSS 라벨(`pod_security`)이 맡고, Kyverno는 그 밖의 운영 규칙을 맡습니다. 코드: 단계 `platform.tf` + `deployment/eks-platform/kyverno.tf` + 차트 `deployment/eks-platform/charts/iac-policies`.

### 사용자 결정 (2026-12-13)

| 항목 | 결정 |
|---|---|
| 버전·정책 형식 | **Kyverno 1.20.0 (차트 3.10.0) + ValidatingPolicy** (`policies.kyverno.io/v1`, CEL). 1.20부터 ClusterPolicy(`kyverno.io`)는 실행되지 않고, 클러스터에 있으면 차트 설치·업그레이드가 막힘 |
| 이미지 경로 | 새 접두어 **`ghcr/`** (원본 ghcr.io, pull-through cache로도 같은 경로). cicd 02-registry 경로 규칙에도 추가 |
| 기본 정책 | repo 안 정책 3개, 각각 선택 (기본 셋 다) |
| 적용 방식 | 기본 **Audit**(리포트만), 사이트가 `action = "Enforce"` 선택 |

### 만드는 것 (`kyverno.enabled = true`)

| Helm 릴리스 | 내용 |
|---|---|
| `kyverno` (namespace kyverno, CRD 포함) | 컨트롤러 4종 mgmt 배치: admission 3, background 2, cleanup 2, reports 2 (`replicas`). 이미지 레지스트리 `<image_registry>/ghcr`. 지울 때 webhook 정리 훅 켬 |
| `iac-policies` (repo 안 차트) | ValidatingPolicy `iac-restrict-registries`, `iac-disallow-latest-tag`, `iac-require-resources` (켠 것만) |

| 정책 | 규칙 |
|---|---|
| restrict-registries | 이미지가 `image_registry/`, 이 계정 ECR `svc/`(앱, 07 기본 레지스트리, 2026-12-17), `allowed_registries`로 시작해야 함 (07 접두어를 바꾸면 `allowed_registries`에 추가) |
| disallow-latest-tag | 태그 없음·`:latest` 금지 (digest `@sha256:`는 허용) |
| require-resources | 컨테이너·초기 컨테이너마다 cpu·memory requests + memory limit (디버그 임시 컨테이너 제외) |

- 대상: Pod와 Pod를 만드는 리소스(Deployment, StatefulSet, DaemonSet, ReplicaSet, Job, CronJob). 배경 검사(background) 켬 → 이미 있는 리소스도 리포트
- Audit: `validationActions = [Audit]`, `failurePolicy = Ignore` (Kyverno가 죽어도 배포를 막지 않음) / Enforce: `[Deny]`, `Fail`
- 제외 namespace (코드 기본): kube-system, kube-public, kube-node-lease, kyverno, istio-system, amazon-cloudwatch, amazon-network-flow-monitor, amazon-guardduty, cert-manager, external-dns, opentelemetry-operator-system + `exclude_namespaces`
- 07-eks-app 앱은 세 규칙을 이미 지킴 (레지스트리 `app/` 경로, latest 거부, requests·memory limit 기본값). CI/CD로 올리는 앱도 같은 규칙을 받음

### 반입 (1.20.0 예)

```bash
for i in kyverno kyvernopre background-controller cleanup-controller reports-controller kyverno-cli readiness-checker; do
  skopeo copy --all docker://ghcr.io/kyverno/$i:v1.20.0 docker://$R/ghcr/kyverno/$i:v1.20.0
done
helm repo add kyverno https://kyverno.github.io/kyverno/ && helm pull kyverno/kyverno --version 3.10.0
helm push kyverno-3.10.0.tgz oci://$R/charts
```

- `image_tag`는 차트 appVersion과 같아야 함 (차트가 태그를 appVersion으로 정함. 입력은 반입 목록·확인용)

### 실계정에서 확인할 것

- 정책 3개가 `Ready`인지 (`kubectl get validatingpolicy`), CEL 식 컴파일 오류가 없는지 — **차트 렌더링은 로컬 helm이 없어 검증 못 함**
- Audit에서 리포트가 쌓이는지 (`kubectl get policyreport -A`), 시스템·addon namespace가 리포트에 안 나오는지. addon namespace 이름이 다르면 제외 목록 보정
- Enforce: latest 이미지·다른 레지스트리·requests 없는 Pod가 거부되는지, Deployment 단계에서 바로 거부되는지
- Istio sidecar(proxyv2, `image_registry`)·istio-validation 초기 컨테이너가 require-resources·restrict-registries를 통과하는지
- 지울 때 webhook 정리 훅이 돌고 `kyverno` webhook 설정이 남지 않는지 (남으면 API 요청이 막힐 수 있음)
- mgmt 노드 자원: Kyverno 컨트롤러 9개 Pod

## 11. KEDA (2026-12-13 구현, mock 테스트 5개 추가 · 33개 통과, 실계정 검증 전)

이벤트 기반 Pod 확장 엔진입니다. 코드: 단계 `platform.tf` + `deployment/eks-platform/keda.tf` + `deployment/eks-pod-roles` 템플릿 `keda`.

### 사용자 결정 (2026-12-13)

| 항목 | 결정 |
|---|---|
| AWS 권한 | keda-operator **Pod Identity 역할에 읽기 권한** (앱 TriggerAuthentication은 `podIdentity.provider: aws`, identityOwner keda) |
| 기본 AWS 지표 | **없음** (`aws_scalers = []` → IAM 역할·endpoint 요구 없음). 이유: 폐쇄망 endpoint 비용·vpce 서브넷 자리(/28에 interface 11개), AWS 권한이 필요 없는 scaler(cron, CPU·메모리, Prometheus, Kafka)도 많음, 06 "기본 꺼짐" 원칙 |
| ScaledObject | **CI/CD 매니페스트** (06은 엔진·권한만, 07은 보조라 넣지 않음) |

### 만드는 것 (`keda.enabled = true`)

| 항목 | 내용 |
|---|---|
| Helm `keda` (namespace keda, CRD 포함) | operator 2 (리더 하나만 일함), metrics server 1, webhooks 1. mgmt 배치, 이미지 `<image_registry>/ghcr/kedacore/…` |
| `aws_scalers`가 있을 때 | Pod Identity 역할 `<np>-role-podkeda-01` + 연결 (keda/keda-operator). 설치는 연결 출력 값을 받아 연결 뒤에 (depends_on 없음) |

| aws_scalers | 권한 (이 계정·리전) | 폐쇄망 endpoint |
|---|---|---|
| sqs | `sqs:GetQueueAttributes`, `GetQueueUrl` (큐 `*`) | interface `sqs` |
| cloudwatch | `cloudwatch:GetMetricData`, `GetMetricStatistics`, `ListMetrics` (리소스 지정 불가 → `*`) | interface `monitoring` |
| dynamodb | `dynamodb:DescribeTable`, `Query`, `DescribeStream`, `ListStreams` (`table/*`) | gateway `dynamodb` |
| kinesis | `kinesis:DescribeStreamSummary` (`stream/*`) | interface `kinesis-streams` |

- 막는 경우: 폐쇄망에서 고른 지표의 endpoint가 없음, 이미지·차트 없음 (8장과 같음)
- 앱 예 (CI/CD): `TriggerAuthentication` spec `podIdentity: { provider: aws }` + `ScaledObject` trigger `aws-sqs-queue` (`queueURL`, `queueLength`, `awsRegion`, `authenticationRef`)
- 05 addon `metrics-server`(metrics.k8s.io)와 KEDA(external.metrics.k8s.io)는 겹치지 않음. 나중에 Prometheus Adapter를 넣을 때 external metrics는 KEDA가 가짐

### 반입 (2.21.1 예)

```bash
for i in keda keda-metrics-apiserver keda-admission-webhooks; do skopeo copy --all docker://ghcr.io/kedacore/$i:2.21.1 docker://$R/ghcr/kedacore/$i:2.21.1; done
helm repo add kedacore https://kedacore.github.io/charts && helm pull kedacore/keda --version 2.21.1 && helm push keda-2.21.1.tgz oci://$R/charts
```

### 실계정에서 확인할 것

- KEDA aws 인증이 EKS Pod Identity 자격 증명(SDK 기본 체인)을 쓰는지 (문서는 IRSA 위주): SQS 큐 길이로 ScaledObject가 0↔N 확장되는지
- 권한 목록이 scaler가 실제로 부르는 API와 맞는지 (CloudTrail AccessDenied 확인)
- metrics server·webhooks 1개로 충분한지, mgmt 배치
- 지울 때 ScaledObject가 남아 있으면 CRD 삭제가 막히지 않는지 (앱 먼저 지우기)

## 12. 실계정 검증 결과 (2026-12-14, 테스트 계정, 폐쇄망 `enable_public = false`)

배포: 00 → 01 → 02-shared → 02-s3 → 04-eks → 05-eks-node (mgmt t3.medium 2, svc t3.medium 1, 클러스터 1.37) → 06 단계별 → 07 → 전체 destroy.

### 실행 위치 (발견 → 결정: VPC 밖, 0장)

- **eksadm(폐쇄망 VPC 안)에서 06을 apply할 수 없음**: IAM endpoint가 없어 IAM API에 못 닿음(`aws iam` 시간 초과). 06은 Pod Identity 역할(lbc·ca·karpenter·keda)과 Karpenter 노드 역할·인스턴스 프로필을 만듦 → plan은 되지만 apply는 IAM에서 실패
- 이번 검증은 test-iac(VPC 밖, 인터넷)에서 실행하고, EKS 비공개 endpoint는 **SSM 포트 포워딩**(`AWS-StartPortForwardingSessionToRemoteHost`, eksadm 경유, 로컬 443 + hosts에 endpoint 이름)으로 붙음 = 0장 "② VPC 밖 실행 서버" 방식과 같음
- **사용자 결정 (2026-12-14)**: 한 환경 배포는 **작업자 PC**(EKS는 VPN 또는 SSM 포트 포워딩), GitLab 구성 후에는 **GitLab Runner** (0장)

### 결과

| 단계 | 결과 |
|---|---|
| ① 기반 + Cluster Autoscaler (12개) | 통과. gp3 기본(옛 gp2는 기본 표시 없음), IngressClass `alb` 기본, PriorityClass 2개. LB Controller: 내부 ALB 생성·삭제. CA: Pending Pod로 svc 노드그룹 1 → 2 (Pod Identity, 폐쇄망 `autoscaling` endpoint) |
| ② Karpenter로 교체 (25 추가·4 삭제) | 통과. EC2NodeClass 조건 모두 True, 약 70초 만에 노드 추가 (04 svc 칸 서브넷, SG = svc 노드그룹 + 클러스터, `ipf-kpnode-01`, IMDSv2 hop 2, 루트 50GB gp3 ebs 키 암호화, 라벨 `iac/role=svc`). 빈 노드 consolidation 삭제 |
| ③ Istio·Kyverno·KEDA | 통과 (세 번째 시도, 아래 문제 1·2). istiod 2·gateway 2·cni 모든 노드, internal NLB `<np>-nlb-istio-01`. Kyverno ValidatingPolicy 3개 Ready, 앱 namespace 리포트 pass, fluent-bit·kube-state-metrics namespace는 fail 리포트 (제외 목록 보정 검토). KEDA 4개 Pod |
| ⑤ KEDA `aws_scalers = ["sqs"]` | 통과. TriggerAuthentication `podIdentity.provider: aws`(identityOwner keda) + SQS 30건 → 2 → 4. **Pod Identity 자격 증명으로 동작 → KEDA에 IRSA 필요 없음**. 단 나중에 켜면 operator 재시작 필요 (아래 문제 4) |
| 07 앱 (nginx-unprivileged) | 통과. namespace 라벨(istio-injection, Pod Security), sidecar 2/2, Ingress `istio` → gateway NLB → 200 |

### 발견한 문제 (1·2·4 수정함 2026-12-14 → 실계정 재확인 통과, 아래 "재확인")

1. **OCI 차트 Helm 릴리스가 apply마다 업그레이드됨**: `aws_ecr_authorization_token`이 plan마다 새 토큰 → `repository_password`가 바뀜 → apply 직후 plan도 변경. 모든 OCI 릴리스 revision이 계속 올라감. **수정함**: 토큰을 helm provider `registries`로 옮김 (`06-eks-pod/platform.tf` `local.chart_registries`, `versions.tf`), `helm_release`의 `repository_username·password`와 eks-platform 입력 `chart_auth` 제거
2. **LB Controller webhook 인증서 교체로 다른 릴리스 실패**: 1번 때문에 LBC가 업그레이드될 때마다 webhook 인증서가 새로 만들어지고, 바로 뒤 istiod 설치가 `mservice.elbv2.k8s.aws` 호출에서 x509 오류. 실패한 `istiod` 릴리스가 클러스터에 남아 다음 apply가 "cannot re-use a name" → `helm uninstall` 후 성공. **수정함**: 1번 + LBC 값 `keepTLSSecret = true`(차트 3.7.1 기본 false라 업그레이드마다 새 인증서) + 모든 `helm_release`에 `atomic = true`(실패하면 되돌려 릴리스를 남기지 않음)
3. **mgmt 노드 용량**: 06을 모두 켜면 mgmt t3.medium 2대로 CPU 부족 (Kyverno Pod Pending). Karpenter 방식에서는 mgmt 노드그룹을 늘리는 주체가 없음 → 손으로 3대. 06 README에 mgmt 크기 안내 필요 (켜는 구성요소별 requests 합)
4. **KEDA aws_scalers를 나중에 켜면 operator가 노드 역할을 씀**: Pod Identity 연결은 Pod 시작 때만 주입 → 연결 후 `kubectl -n keda rollout restart deploy/keda-operator` 필요 (Helm 값이 같으면 Pod 재시작 없음). **수정함**: 연결 ID를 operator Pod 주석 `iac/pod-identity-association`(KEDA 값 `podAnnotations.keda`)에 넣음 → 연결이 생기거나 바뀌면 operator가 다시 뜸
5. 작은 것: istiod·gateway 2개가 같은 노드에 뜸 (분산 규칙 없음), Karpenter 노드 EC2 Name이 호스트 이름 (이름 규칙과 다름), 06 계약 `placement.svc.tolerations`에 사이트 taint가 없음 (svc 노드그룹 taint가 있으면 07 앱이 못 올라감 — 이번엔 taint 없는 Karpenter 노드에 뜸)

### 재확인 (2026-12-14 5차, 수정 1·2·4 + 07 runAsNonRoot)

배포: 00 → 01 → 02-shared → 04-eks → 05-eks-node (mgmt **t3.large 3**, app 1) → 06 `test-p3`(LB Controller·Karpenter·Istio·Kyverno·KEDA) → `test-p5`(KEDA sqs) → 07 → 06 지우고 새로 설치 → 전체 destroy. 02-s3 생략.

| 확인 | 결과 |
|---|---|
| 1. apply 직후 다시 plan | 통과. `No changes`, Helm 릴리스 revision 그대로 (새로 설치 뒤에도 10개 모두 revision 1, plan 변경 0) |
| 2. LBC 업그레이드 뒤 webhook 인증서 | 통과. `helm upgrade --reuse-values`(revision 2) 뒤 secret `aws-load-balancer-tls`·webhook caBundle 그대로, Service 생성·istiod 재시작 정상 (`keepTLSSecret`) |
| 2. `atomic` | 일부 통과. 실패한 릴리스는 되돌려짐 (istio-ingressgateway·karpenter·keda). **단 되돌리기(uninstall) 자체가 실패하면 릴리스가 `uninstalling`으로 남아 다음 apply가 "cannot re-use a name"** (Kyverno, 아래 문제 7) → `helm uninstall <이름> -n <ns> --no-hooks` 후 apply |
| 3. KEDA aws_scalers 나중에 켜기 | 통과. `test-p5` apply만으로 keda-operator Pod 다시 뜸 (주석 `iac/pod-identity-association`, `AWS_CONTAINER_CREDENTIALS_FULL_URI` 주입), SQS 30건 → 15~30초 만에 2 → 4 |
| 07 root 이미지 | 통과 (07 README 5장) |

**새로 발견한 문제 (수정함, mock 테스트 33개 통과, 실계정 새로 설치로 확인)** — 지난번은 06을 단계별(①→②→③)로 깔아 드러나지 않았음. 한 번에 설치하면:

6. **LB Controller와 동시에 설치되는 릴리스 실패**: LBC webhook `mservice.elbv2.k8s.aws`(failurePolicy Fail)가 모든 Service 생성에 걸림 → LBC Pod가 준비되기 전 Karpenter·KEDA Service 생성이 "no endpoints available for service aws-load-balancer-webhook-service"로 실패. Karpenter가 없으니 svc 노드가 없어 Istio gateway도 시간 초과. **수정**: 처음엔 LBC 릴리스 이름을 각 Pod 주석에 넣는 값 참조로 고쳐 실계정 새로 설치로 확인. 이후 **사용자 결정으로 LB Controller를 필수**로 바꾸고 순서를 `depends_on = [helm_release.lbc]`(CA·Karpenter·istio-base·Kyverno·KEDA)로 바꿈 (Helm 릴리스끼리라 plan 부작용 없음, mock 테스트 33개 통과, **2026-12-15 실계정 재확인 통과**, 아래)
7. **Kyverno 설치 전 훅이 노드를 못 찾음**: `kyverno-check-legacy-policies` Job(차트 3.10 `upgrade.legacyPolicyCheck`)은 컨트롤러 배치 값을 쓰지 않고 `global.nodeSelector·tolerations`를 씀 → 모든 노드에 taint가 있으면(mgmt taint + 사이트 taint, Karpenter 노드 없음) Pending → 120초 뒤 실패. 되돌리기의 삭제 전 훅(scale-to-zero)도 서비스 계정이 없어 실패 → 릴리스가 남음. **수정**: Kyverno `global.nodeSelector·tolerations` = mgmt 배치 (훅 Job 모두)

새로 설치 결과: 44개 한 번에 apply 성공 (LBC 28초 → istiod·Karpenter·KEDA·gateway·Kyverno 순), 다시 plan 변경 0.

### LB Controller 필수화 재확인 (2026-12-15, `51c2d50`)

기반 00 → 01 → 02-shared → 04 → 05 (mgmt t3.large 3) 새로 배포, 06 설정 = Karpenter·Istio·Kyverno·KEDA(sqs) 전부.

| 확인 | 결과 |
|---|---|
| 기존 배포 이동: 6차 코드(`c2d4a2b`)로 06 설치(44개) → 7차 코드로 plan | `moved` 2건(LBC 릴리스, LBC Pod Identity 연결)은 주소만 이동. 변경 5건(istio gateway·istiod·karpenter·keda·kyverno)은 6차 순서용 주석 `iac/lb-controller` 제거뿐 — 6차 코드로 배포한 곳에서 한 번만 생김 |
| 그 apply 뒤 다시 plan | 변경 0 |
| 06 지우고 7차 코드로 새로 설치 | 44개 한 번에 성공 (약 4분), 다시 plan 변경 0. Pod 89개 Running (+ Kyverno 마이그레이션 Job 완료) |
| 07 앱(IngressClass `istio`) | apply 5개, 다시 plan 변경 0. 앱 Pod에서 NLB 주소로 요청 → 200 (생성 직후 첫 요청은 503, 10초 뒤 200) |

tfvars의 옛 `lb_controller = { enabled = true }`는 입력 형식에 없는 속성이라 무시됨 (6차 코드 설치에만 씀, 7차 확인은 그 줄을 뺀 파일로 함).
