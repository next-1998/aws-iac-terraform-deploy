# 07-eks-app — 서비스용 Pod (설계)

> **상태**: **설계 (2026-12-10 반영: 이미지 앱만, 입력 형식)** + EKS 접속 골격 (2026-12-04, 실계정 검증 전). 앱 코드는 아직 없음 ([06-eks-pod 6장](../06-eks-pod/README.md#6-구현-순서-제안) 3번). 관리용 Pod는 [06-eks-pod](../06-eks-pod/README.md)에서 다룹니다.
>
> EKS 접속·실행 위치는 06-eks-pod와 같은 코드입니다 → [06-eks-pod README 0장](../06-eks-pod/README.md#0-eks-접속-0607-공용-코드-있음). 이 단계 스위치는 `eks_app_enabled`, 서비스용 배치 값은 `placement.svc`.

## 1. 한눈에 보기

EKS 위에 **서비스(업무) 워크로드**를 배포하는 단계입니다.

- **쓰는 경우 (사용자 결정, 2026-12-04)**: 업무 앱을 **컨테이너 이미지로 EKS에 올리는 프로젝트**에서 씁니다. 그런 프로젝트가 아니면 배포하지 않습니다 (선택 단계).
- **맡는 범위 (사용자 결정, 2026-12-04): 이미지 앱만.** 이미 만들어진 이미지를 그대로 올리는 앱(소스 빌드 없음)을 이 단계가 배포합니다.
  - 소스에서 이미지를 만들어 배포하는 앱은 **CI/CD 파이프라인**이 배포합니다 (Terraform이 배포하지 않음).
  - **한 앱은 07 또는 CI/CD 한쪽만** 관리합니다. 같은 앱을 둘이 관리하면 서로 덮어씁니다.
- 06-eks-pod가 깔아 둔 기반(LB Controller, IngressClass, StorageClass)을 씁니다 → 06-eks-pod 다음 번호 (번호 원칙)
- 관리용 변경(06-eks-pod)이 서비스 배포에 영향을 주지 않도록 state를 분리합니다.

## 2. 노드 배치 (06-eks-pod와 같은 원칙)

| 클러스터 구성 | 서비스용 Pod |
|---|---|
| 관리 노드(mgmt 칸) + 서비스 노드(svc 칸) | svc 노드에만 (`nodeSelector: iac/role = svc`) |
| mgmt 칸 노드그룹만 | 같은 노드 공유 (배치 지정 없음) |

판단은 05-eks-node 계약 값(`placement.separated`)으로 코드가 자동으로 합니다.

## 3. 앱 입력 (사용자 결정 2026-12-04, 세부 형식은 구현 때 확인)

입력은 `src/apps.csv` 또는 tfvars `apps` (같은 앱이 두 곳에 있으면 plan 에러, 다른 단계 CSV와 같은 방식).

| 항목 | 내용 |
|---|---|
| 이름, namespace | 앱 이름 (k8s 이름 규칙), 넣을 namespace (없으면 이 단계가 만듦) |
| 이미지 | **태그 필수** (`latest` 거부). 경로 규칙은 06-eks-pod 4장과 같음, 업무 앱은 `<레지스트리>/app/<서비스>/…` |
| replicas, 리소스 | 개수, CPU·메모리 requests/limits (필수) |
| 포트, ingress | 컨테이너 포트, 외부 노출 여부·호스트·경로 (06의 IngressClass `alb` 또는 Istio) |
| HPA | 최소·최대, CPU 목표 (선택) |
| PVC | 크기, StorageClass (06의 gp3·EFS, 선택) |
| env, Secret 참조 | 환경 변수, Secret 이름 (06 External Secrets를 쓰면 그 Secret) |
| AWS 권한 | Pod Identity 정책 (선택) |

**만드는 것**: namespace, Deployment, Service, Ingress, HPA, PDB(replicas 2 이상), ServiceAccount + Pod Identity 역할 `<np>-role-app<앱>-01`

## 4. 정할 것

| # | 항목 | 상태 |
|---|---|---|
| 1 | 워크로드 배포 방식 | 정함: 이미지 앱 = 07, 소스 빌드 앱 = CI/CD. 한 앱은 한쪽만 |
| 2 | 앱 입력 형식 | 정함 (3장). 열 이름·기본값은 구현 때 확인 |
| 3 | OpenSearch 로그 | 서비스 namespace를 05-eks-node `eks_log_namespaces`에 넣으면 namespace별 로그 그룹·인덱스 |
| 4 | 이미지 저장소 | 경로 규칙 `app/<서비스>/…` (cicd repo 02-registry와 같음). 저장소를 어디에 만들지(사이트 ECR / DevOps 중앙 ECR)는 레지스트리 입력과 같이 (06 정할 것 9) |
| 5 | 이미지 반입 | 이미지 앱은 이미 있는 이미지를 반입 (06-eks-pod 4장과 같은 방법) |
| 6 | namespace 한도 | ResourceQuota·LimitRange를 namespace마다 둘지 (제안: 선택 입력) |

- 읽는 값: `/iac/<site>/04-eks/cluster`, `/iac/<site>/05-eks-node/nodes`, `/iac/<site>/06-eks-pod/platform`
