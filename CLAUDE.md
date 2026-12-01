# CLAUDE.md — aws-iac-terraform-deploy

서비스 계정에 사이트 하나를 배포하는 Terraform repo. 자세한 설계와 배포 순서는 [README.md](README.md), 이름 규칙은 [NAMING.md](NAMING.md)를 먼저 읽는다.

## 함께 쓰는 repo
- 생성 모듈은 `aws-iac-terraform-module` repo를 **같은 상위 폴더**에 두고 상대경로로 참조한다.
  - 예: `deployment/<조합>/` → `source = "../../../aws-iac-terraform-module/module/..."`
  - 두 repo는 **같은 브랜치**로 맞춰서 작업한다 (현재 작업 브랜치: `tf1.17-aws6_mgkim`).
- 모듈을 추가·수정해야 하면 module repo에서 하고, 조합은 이 repo의 `deployment/`에서 한다.

## 구조 요약
- 단계 폴더: `00-bootstrap` → `01-network` → `02-*` → `03-*` → `04-eks` → `05-pod`
  - 같은 번호끼리는 서로 의존하지 않는다 (병렬 apply 가능). 앞 단계 값은 **Parameter Store**(`/iac/<site>/<단계>/...`)로 읽는다.
  - 삭제는 번호의 반대 순서.
- `deployment/`: 조합 코드. `<유형>-common`(1차: 서브넷·공통 SG·IAM 등) + `<유형>-<용도>`(2차: 목적 리소스).
- `legacy/`: 이전 구조 코드. 참고용, 수정·실행하지 않는다.

## 버전
- Terraform `>= 1.17`, AWS provider `6.74.0` (브랜치 `tf1.17-aws6_mgkim` 기준). `tf1.15-aws5_mgkim` 브랜치는 이전 버전용.

## 테스트 (mock provider, AWS 접속 없음)
```bash
terraform -chdir=tests init && terraform -chdir=tests test
terraform -chdir=01-network init -backend=false && terraform -chdir=01-network test   # 단계별 동일
bash tests/nested_checks.sh
```
코드를 바꾸면 관련 단계의 테스트를 돌린다. 실제 `apply`는 사용자가 요청할 때만.

## 커밋하지 않는 파일 (.gitignore)
`backend.hcl`, `test.tfvars`, `*.pem`, `.terraform/`, `*.tfplan`. 계정 ID·키·비밀번호 같은 비밀값을 커밋하지 않는다.

## 작업 방식 (PC 두 대에서 Claude Code 사용)
- 작업 시작: `git pull` (module repo도 같이). 작업 끝: 아래 "작업 현황"을 갱신하고 커밋·push.
- 다른 PC의 Claude는 이 파일만 보고 이어서 작업하므로, 진행 중인 일과 다음 할 일을 구체적으로 적는다.

## 작업 현황
<!-- 작업을 마칠 때마다 갱신. 최신 내용이 위로. -->
- 2026-12-01: PC 간 작업 공유용 CLAUDE.md 추가 (코드 변경 없음). 새 PC에서는 두 repo를 같은 상위 폴더에 clone하고 `tf1.17-aws6_mgkim` 브랜치로 맞출 것.
- 2026-11-30까지: 최근 작업은 04-eks 단계 추가(클러스터·노드그룹·애드온), 내부 서브넷 private NAT 라우팅.
- 04-eks 주요 결정 (실계정 검증 완료, 2026-11-30):
  - 노드그룹은 launch template만 사용. custom AMI가 있으면 최우선, 없으면 클러스터 버전의 최신 EKS 최적화 AMI. IMDS hop limit 기본 2.
  - 애드온은 `04-eks/src/addons.csv`에서 선택하고, 애드온 설정 JSON은 tfvars `eks_addon_configs`에 둔다. 설정 병합 순서: 코드 기본값 < tfvars < 코드 강제값.
  - adot는 선택. ECR Public 이미지라 폐쇄망(`enable_public=false`)에서는 plan 단계에서 차단.
  - cloudwatch-observability의 Application Signals는 기본 off (모든 pod에 agent를 자동 주입하므로). 사이트가 tfvars로 켤 수 있음.
  - community 애드온(fluent-bit, external-dns)은 애드온 쪽 Pod Identity 파라미터를 거부하므로 `aws_eks_pod_identity_association`을 별도로 먼저 만든다.
  - 컨테이너 로그: fluent-bit → CloudWatch Logs (namespace별 `/pod/<ns>`, `/pod/_others`, `/node`).
    - OpenSearch 연결은 D 방식(CloudWatch Logs subscription → Firehose → OpenSearch)으로 한다.
    - Lambda 없이 D가 안 되면 D'(fluent-bit 2차 output → Firehose)로 바꾼다.
  - internal(100.64) 서브넷이 사내망·peering으로 나갈 때는 같은 AZ의 private NAT를 거친다. EFS·캐시 자체 서브넷은 local 경로만 둔다 (외부에서 써야 하면 routable 네트워크를 쓴다).
- 다음 할 일 (순서대로):
  1. 03-opensearch 단계 설계·구현 (새 단계, 04-eks 다음, 05-pod 앞)
  2. 04-eks에 OpenSearch 로그 연결 (D 방식 검증, 안 되면 D')
  3. 05-pod: 기본 StorageClass(현재 클러스터에 없음), Helm(LB Controller 등), 워크로드. 애드온은 이미 04-eks에 있음.
  - 기타:
    - 테스트 계정 정리 스크립트 수정. AWS Backup의 EKS 복구 지점은 부모(composite)를 지우기 전에 하위 복구 지점부터 지워야 한다.
    - NAT 경로(internal → private NAT) 실계정 검증. TGW가 있는 환경이 필요하다.
