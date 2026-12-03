# 07-eks-app — 서비스용 Pod (설계 초안)

> **상태**: 설계 초안. 코드 없음. 관리용 Pod는 [06-eks-pod](../06-eks-pod/README.md)에서 다룹니다.

## 1. 한눈에 보기

EKS 위에 **서비스(업무) 워크로드**를 배포하는 단계입니다.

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
| 1 | 워크로드 배포 방식 | Terraform(Helm 차트·매니페스트)으로 관리 / 또는 이 단계는 namespace·권한·ingress까지만 만들고 앱은 CI/CD(Helm, ArgoCD 등)가 배포 |
| 2 | 앱 단위 | 서비스(namespace)마다 설정 묶음: namespace, 리소스 한도(ResourceQuota·LimitRange), ingress, 서비스 계정·Pod Identity |
| 3 | OpenSearch 로그 | 서비스 namespace를 05-eks-node `eks_log_namespaces`에 넣으면 namespace별 로그 그룹·인덱스 |

- 읽는 값: `/iac/<site>/04-eks/cluster`, `/iac/<site>/05-eks-node/nodes`, `/iac/<site>/06-eks-pod/platform`
