# 05-eks-node CSV

## 노드그룹 `src/node_groups.csv`

노드그룹마다 한 줄 (선택). 파일이 없으면 tfvars(`eks_node_groups`)만 씁니다. 예제: `node_groups.example.csv` (적용되지 않음)

| 열 | 값 | 비우면 |
|---|---|---|
| `no` | 순번 (1 이상 정수, 중복 불가) | 필수 |
| `name` | 노드그룹 키 (소문자로 시작, 소문자·숫자 10자 이하). 이름 `<접두어>-ng-<name>-01` | 필수 |
| `slot` | `mgmt` (/24) · `svc1` · `svc2` · `svc3` (/23) | 필수 |
| `instance_types` | 인스턴스 유형, 여러 개는 `;` (같은 크기로) | 필수 |
| `min_size`, `desired_size`, `max_size` | 노드 수 (max_size는 서브넷 IP로 검사) | 2, 2, 3 |
| `disk_size` | 루트 디스크 GB | 50 |
| `capacity_type` | `ON_DEMAND` 또는 `SPOT` | `ON_DEMAND` |
| `architecture` | `x86_64` 또는 `arm64` | `x86_64` |
| `ami_id` | custom AMI (고객 보안 이미지, 최우선) | EKS 최적화 AL2023 |
| `labels` | `k=v;k=v` | 없음 (`iac/role`은 코드가 자동) |
| `taints` | `key=value:NoSchedule;key:NoExecute` (NoSchedule, NoExecute, PreferNoSchedule). 서비스별 전용 노드일 때 | 없음 (관리 노드 taint는 코드가 자동) |
| `metadata_hop_limit` | 1 또는 2 | 2 |
| `max_unavailable` | 업데이트 때 동시에 교체할 노드 비율(%) | 33 |
| `memo` | 메모 (Terraform은 쓰지 않음) | |

- 한 노드그룹은 tfvars나 CSV 한 곳에만 적습니다 (같은 이름이면 plan에서 막힘).
- 잘못된 행은 줄 번호와 이유를 보여 주고 plan에서 막습니다.
- `slot = mgmt` 노드그룹이 하나 이상 있어야 합니다. mgmt와 svc 노드그룹이 함께 있으면 관리·서비스 노드가 자동으로 분리됩니다 (`placement.tf`).

## addon `src/addons.csv`

열: `no, name, enabled, version, memo`. 버전을 비우면 클러스터 버전의 EKS 기본 버전. 지원 목록은 `addons.tf`.
노드보다 먼저 까는 addon(vpc-cni, kube-proxy, eks-pod-identity-agent)은 넣지 않습니다 (04-eks `cluster.csv`의 버전 열).
