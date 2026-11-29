# 03-compute

EC2 유형 전체를 하나의 state로 만듭니다. 사이트마다 구성이 다르므로 `main.tf`의 모듈 호출과 `terraform.tfvars`를 사이트에 맞게 고칩니다.

| 모듈 | 조합 코드 | 단계 |
|---|---|---|
| `ec2_common` | `deployment/ec2-common` (서브넷, 라우트, 공통 SG, 주말 중지) | 1차 조합 |
| `ec2_was`, `ec2_webide` | `deployment/ec2-was`, `deployment/ec2-webide` | 2차 조합 (용도별) |
| `ec2_eksadm` | `deployment/ec2-eksadm` | EKS 관리 서버, bastion 역할 겸함 (`eksadm.enabled`, 기본 꺼짐). kubectl, helm, k9s, docker, awscli, git을 00-bootstrap 도구 버킷에서 설치. contract `ec2.eksadm`(instance_id, role_arn, sg_id)을 04-eks가 읽음 |

- 입력: `/iac/<site>/01-network/*`, `/iac/<site>/02-shared/shared` (인증서)
- 출력: `/iac/<site>/03-compute/ec2` (공통 SG, 용도별 SG — 04-eks가 EKS API 접근 허용에 사용)
- 순서: 01-network → 02-shared → **03-compute**
- 서브넷: 태그 `Use-ec2` 서브넷 → 없으면 자기 서브넷(v1 ec2 칸 또는 내부 대역 고정 칸) → 둘 다 없으면 plan 에러. `ec2_subnet_access`(예: `["db", "efs"]`)로 서브넷에 `Access-<유형>` 태그를 붙이면 DB·EFS SG가 이 대역을 허용 (그 단계를 다시 apply)
- 용도를 추가할 때는 `deployment/ec2-<용도>`를 비슷한 것에서 복사해 만들고 `main.tf`에서 호출합니다.
