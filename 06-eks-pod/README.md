# 06-eks-pod — 관리용 Pod (설계 초안)

> **상태**: 설계 초안 + **EKS 접속 골격 (2026-12-04, 실계정 검증 전)**. 관리용 구성요소 코드는 아직 없음. 서비스용 Pod는 [07-eks-app](../07-eks-app/README.md)에서 다룹니다.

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
| EKS 주소 DNS | 필요 없음 (VPC 안) | 서비스 VPC에 Route 53 Resolver inbound endpoint + runner 쪽 forwarding rule (**없음**: 중앙 네트워크팀 요청 또는 01-network 선택 항목으로 추가할지 그때 결정) |
| AWS 자격 증명 | eksadm 인스턴스 역할 (06·07 state 버킷·Parameter Store 읽기 권한 필요) | runner가 서비스 계정 역할을 assume (다른 단계와 같은 방식) |

- 04-eks는 **04-eks를 apply한 주체**도 관리자로 등록합니다. 06·07을 다른 주체로 돌리면 그 주체가 위 방법 중 하나로 관리자여야 합니다.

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

## 3. 이 단계가 만드는 것 (초안)

**설치 주체와 실행 위치를 나눕니다.** 플랫폼 구성요소는 모두 06-eks-pod가 설치하지만, **서비스 트래픽이 Pod를 지나가는 것(데이터 플레인)은 svc 노드**에 둡니다. 관리 노드가 따로 없으면 모두 같은 노드입니다.

| 구성요소 | 역할 | 트래픽이 Pod를 지나가나 | 실행 위치 (분리 시) |
|---|---|---|---|
| 기본 StorageClass | gp3, ebs 키 암호화, `WaitForFirstConsumer` (지금 클러스터에 기본 StorageClass 없음) | - (리소스만) | - |
| **AWS Load Balancer Controller** | ALB·NLB를 만들고 대상 등록 (ALB는 AWS 관리형, 대상은 Pod IP로 직접) | 아니요 (컨트롤러만) | **mgmt** |
| IngressClass `alb` | LB Controller용 | - | - |
| **NGINX Ingress Controller** | L7 프록시. 앞단은 NLB(LB Controller가 생성) | **예** (모든 요청이 nginx Pod 통과) | **svc** (또는 전용 ingress 노드그룹) |
| **Istio** istiod (컨트롤 플레인) | 설정 배포, 인증서 | 아니요 | **mgmt** |
| **Istio** ingress/egress gateway | 메시 출입구. 앞단은 NLB | **예** | **svc** |
| **Istio** sidecar (또는 ambient ztunnel) | 서비스 Pod 옆에서 트래픽 처리 | **예** | 서비스 Pod를 따라감 (07-eks-app namespace에 주입 켬) |
| (선택) 운영 도구 | 사이트가 고름 (예: 대시보드 등) | 아니요 | mgmt |

- 데이터 플레인을 mgmt 노드에 두면 서비스 트래픽 증가가 관리 도구에 영향을 주고, mgmt 노드 크기를 서비스 기준으로 키워야 함 → svc 노드에 둠
- L7 입구는 **ALB만(기본) 또는 Istio** 중 사이트가 선택 (정할 것 6, 사용자 결정). NGINX 행은 나중에 추가할 때의 배치 기준으로 남겨 둠
- 폐쇄망: 세 차트 모두 이미지를 리전 ECR(또는 사설 레지스트리)로 옮겨 두고 설치

- 읽는 값: `/iac/<site>/04-eks/cluster` (주소, CA, OIDC), `/iac/<site>/05-eks-node/nodes` (Pod Identity 역할, 노드그룹·배치)
- 결과: `/iac/<site>/06-eks-pod/platform` (StorageClass 이름, IngressClass 이름, LB Controller 준비 여부, 배치 값) → 07-eks-app이 읽음

## 4. 정할 것

| # | 항목 | 제안 |
|---|---|---|
| 1 | 서비스 단계 이름 | `07-eks-app` |
| 2 | 노드 라벨 키 | `iac/role` (값 `mgmt` / `svc`) |
| 3 | 관리용 구성 범위 | StorageClass + LB Controller + IngressClass부터 |
| 4 | Helm 차트 반입 (폐쇄망) | 차트를 tools 버킷(S3)이나 ECR(OCI)에 미리 올려 두고 거기서 설치 |
| 5 | Terraform 실행 위치 | **정함 (사용자, 2026-12-04)**: 같은 코드로 eksadm(지금) 또는 VPC 밖 실행 서버(TGW, 나중에) → 0장 "실행 위치" |
| 6 | L7 입구 | **결정 (사용자)**: 사이트별로 **ALB만**(기본) 또는 **Istio**(NLB → Istio ingress gateway) 중 선택. NGINX는 지금 만들지 않고 나중에 추가 가능하게 둠 |
| 7 | 데이터 플레인 전용 노드 | 기본은 svc 노드. 트래픽이 크면 ingress 전용 노드그룹(svc 칸, 라벨 `iac/role = ingress`) 옵션 |

## 5. 배포 순서

04-eks → 05-eks-node → **06-eks-pod** → 07-eks-app
