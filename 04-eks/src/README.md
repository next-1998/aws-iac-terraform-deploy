# 04-eks 클러스터 CSV

클러스터 설정을 `src/cluster.csv`에 **한 줄**로 넣습니다 (선택). 파일이 없으면 tfvars(`eks_cluster`)를 씁니다. 둘 다 있으면 plan에서 막습니다. 예제: `cluster.example.csv` (적용되지 않음)

| 열 | 값 | 비우면 |
|---|---|---|
| `key` | 클러스터 키 (소문자로 시작, 소문자·숫자 10자 이하). 이름 `<접두어>-eks-<key>-01` | 필수 |
| `kubernetes_version` | 예 `1.37` | 필수 |
| `service_ipv4_cidr` | Service 대역 (사내망·VPC 대역과 겹치면 안 됨) | 필수 |
| `support_type` | `STANDARD` 또는 `EXTENDED` | `STANDARD` |
| `endpoint_public_access` | `true` 또는 `false` | `false` |
| `admin_role_arns` | 클러스터 관리자 IAM 역할 ARN, 여러 개는 `;` | 없음 (Terraform 실행 역할·eksadm은 자동) |
| `backup_plans` | 02-shared 백업 플랜 이름, 여러 개는 `;` | 없음 |
| `log_retention_days` | 컨트롤 플레인 로그 보관 일수 | 14 |
| `control_plane_node_group` | 컨트롤 플레인 서브넷: 태그 `Use-eks-<값>` 서브넷이 있으면 그것, 없으면 내부 대역 mgmt 칸 | `mgmt` |
| `vpc_cni_version`, `kube_proxy_version`, `pod_identity_agent_version` | 노드보다 먼저 까는 addon 버전 (`vX.Y.Z-eksbuild.N`) | 클러스터 버전의 EKS 기본 버전 |
| `memo` | 메모 (Terraform은 쓰지 않음) | |

- 잘못된 값은 이유를 보여 주고 plan에서 막습니다.
- 노드그룹·나머지 addon은 05-eks-node의 `src/node_groups.csv`, `src/addons.csv`.
