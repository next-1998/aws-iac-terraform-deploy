# 06-eks-pod — 관리용 Pod (설계 초안)

> **상태**: 설계 초안. 코드 없음. 서비스용 Pod는 [07-eks-app](../07-eks-app/README.md)에서 다룹니다.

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
| 5 | Terraform 실행 위치 | private API라 VPC 안에서 실행해야 함 (eksadm 또는 VPC 안 실행 서버) |
| 6 | L7 입구 | **결정 (사용자)**: 사이트별로 **ALB만**(기본) 또는 **Istio**(NLB → Istio ingress gateway) 중 선택. NGINX는 지금 만들지 않고 나중에 추가 가능하게 둠 |
| 7 | 데이터 플레인 전용 노드 | 기본은 svc 노드. 트래픽이 크면 ingress 전용 노드그룹(svc 칸, 라벨 `iac/role = ingress`) 옵션 |

## 5. 배포 순서

04-eks → 05-eks-node → **06-eks-pod** → 07-eks-app
