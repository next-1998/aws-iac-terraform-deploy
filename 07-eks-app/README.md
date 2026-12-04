# 07-eks-app — 서비스용 Pod (설계 초안)

> **상태**: 설계 초안 + **EKS 접속 골격 (2026-12-04, 실계정 검증 전)**. 앱 자리 코드는 아직 없음. 관리용 Pod는 [06-eks-pod](../06-eks-pod/README.md)에서 다룹니다.
>
> EKS 접속·실행 위치는 06-eks-pod와 같은 코드입니다 → [06-eks-pod README 0장](../06-eks-pod/README.md#0-eks-접속-0607-공용-코드-있음). 이 단계 스위치는 `eks_app_enabled`, 서비스용 배치 값은 `placement.svc`.

## 1. 한눈에 보기

EKS 위에 **서비스(업무) 워크로드**를 배포하는 단계입니다.

- **쓰는 경우 (사용자 결정, 2026-12-04)**: 업무 앱을 **컨테이너 이미지로 만들어 EKS에 올리는 프로젝트**에서 씁니다. 그런 프로젝트가 아니면 배포하지 않습니다 (선택 단계).
- 06-eks-pod가 깔아 둔 기반(LB Controller, IngressClass, StorageClass)을 씁니다 → 06-eks-pod 다음 번호 (번호 원칙)
- 관리용 변경(06-eks-pod)이 서비스 배포에 영향을 주지 않도록 state를 분리합니다.

## 2. 노드 배치 (06-eks-pod와 같은 원칙)

| 클러스터 구성 | 서비스용 Pod |
|---|---|
| 관리 노드(mgmt 칸) + 서비스 노드(svc 칸) | svc 노드에만 (`nodeSelector: iac/role = svc`) |
| mgmt 칸 노드그룹만 | 같은 노드 공유 (배치 지정 없음) |

판단은 05-eks-node 계약 값(`placement.separated`)으로 코드가 자동으로 합니다.

## 3. 정할 것

| # | 항목 | 선택지 |
|---|---|---|
| 1 | 워크로드 배포 방식 | **정함 (사용자, 2026-12-04): 실제 앱은 CI/CD 파이프라인이 배포.** 이 단계(Terraform)가 맡을 범위는 정할 것 (namespace·권한·ingress·이미지 저장소 등 앱이 올라갈 자리) |
| 2 | 앱 단위 | 서비스(namespace)마다 설정 묶음: namespace, 리소스 한도(ResourceQuota·LimitRange), ingress, 서비스 계정·Pod Identity |
| 3 | OpenSearch 로그 | 서비스 namespace를 05-eks-node `eks_log_namespaces`에 넣으면 namespace별 로그 그룹·인덱스 |
| 4 | 이미지 저장소 | 앱 이미지를 둘 ECR 리포지토리를 이 단계에서 만들지 (앱마다, 스캔·보관 규칙·암호화) / 고객 기존 레지스트리(Harbor 등)를 쓸지 |
| 5 | 이미지 빌드·push | 누가 어디서 이미지를 만들어 올리는지 (고객 CI/CD, eksadm의 docker 등). 폐쇄망이면 push 경로(ECR VPC endpoint)도 확인 |

- 읽는 값: `/iac/<site>/04-eks/cluster`, `/iac/<site>/05-eks-node/nodes`, `/iac/<site>/06-eks-pod/platform`
