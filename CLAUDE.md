# CLAUDE.md — aws-iac-terraform-deploy

서비스 계정에 사이트 하나를 배포하는 Terraform repo. 자세한 설계와 배포 순서는 [README.md](README.md), 이름 규칙은 [NAMING.md](NAMING.md)를 먼저 읽는다.

## 함께 쓰는 repo
- 생성 모듈은 `aws-iac-terraform-module` repo를 **같은 상위 폴더**에 두고 상대경로로 참조한다.
  - 예: `deployment/<조합>/` → `source = "../../../aws-iac-terraform-module/module/..."`
  - 두 repo는 **같은 브랜치**로 맞춰서 작업한다 (현재 작업 브랜치: `tf1.17-aws6_mgkim`).
- 모듈을 추가·수정해야 하면 module repo에서 하고, 조합은 이 repo의 `deployment/`에서 한다.

## 구조 요약
- 단계 폴더: `00-bootstrap` → `01-network` → `02-*` → `03-*` → `04-eks`(클러스터) → `05-eks-node`(노드·addon) → `06-eks-pod` → `07-eks-app` (06·07은 EKS 접속 골격만 있고 나머지는 설계·보류)
  - 같은 번호끼리는 서로 의존하지 않는다 (병렬 apply 가능). 앞 단계 값은 **Parameter Store**(`/iac/<site>/<단계>/...`)로 읽는다.
  - 삭제는 번호의 반대 순서.
- `deployment/`: 조합 코드. `<유형>-common`(1차: 서브넷·공통 SG·IAM 등) + `<유형>-<용도>`(2차: 목적 리소스). EC2는 `ec2-app` 하나를 03-compute가 용도마다 호출 (서버 목록은 `03-compute/src/*.csv`).

## 설계 원칙 (사용자가 정함, 지킬 것)
- **Lambda 사용 지양**: 운영 시 Lambda가 관리 포인트(코드·런타임 버전·권한·장애)가 되므로 최대한 쓰지 않는다. AWS 관리형 기능이나 Terraform 리소스로 해결할 수 있으면 그쪽을 택한다. 꼭 필요하면 이유를 남기고 사용자에게 먼저 확인한다.
- **단계 번호**: 같은 번호 단계는 서로 읽지 않는다 (Parameter Store 계약). 앞 번호 값을 읽어야 하면 번호를 올린다. 번호가 밀리더라도 원칙을 지킨다.
- **네트워크**
  - routable 네트워크: 서브넷은 **01-network**가 만들고, 태그(`Use-*`, `Access-*`)도 01-network가 붙인다 (`purpose_subnets`의 `use`·`access`).
    - 이유: routable 대역은 고객사 사정(할당 대역, 사내망 연결)에 따라 달라 유형을 정하기 어렵다. 그래서 설계한 내용을 사이트가 tfvars로 직접 지정한다 (코드가 배치 규칙을 강제하지 않음).
  - internal 네트워크(100.64): **각 단계가** 자기 서브넷을 만들고 태그·라우팅도 직접 설정한다 (내부 대역 고정 칸).
    - 이유: internal 대역은 우리가 임의로 써도 되므로 내부 규칙(유형별 고정 칸)을 정해 코드가 자동 배치한다. 새 유형은 내부 대역 레이아웃(`deployment/network-base/layout.tf`)에 칸을 정해 넣는다.
  - 리소스 단계는 `Access-<종류>` 태그 서브넷을 plan 때 조회해 SG 기본 허용에 넣는다. 다른 단계가 만든 internal 서브넷 태그는 그 단계 apply 뒤 다시 apply해야 반영된다.
  - **routable에 두는 리소스는 서브넷 태그(`Use-<종류>`)로 골라 배치한다** (사용자 원칙, 2026-12-15). 위치를 코드에 고정하지 않고, 사이트가 `purpose_subnets`로 서브넷과 태그를 정한다. 태그 서브넷이 없을 때만 정해진 기본 위치(예: transit, 내부 칸)를 쓴다.
    - 예: EKS 컨트롤 플레인 `Use-ekscp`, Resolver inbound `Use-rslvin`(→ transit), DevOps Resolver outbound `Use-rslvout`(→ transit), eksadm `Use-eksadm`(→ `Use-ec2`)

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

## 할 일 목록 (2026-12-18 사용자와 정한 순서, 진행하면 상태 갱신)
상태: ✅ 끝남·결정 · 🔄 진행 중 · ⏸ 보류 · ✖ 안 함 · (빈칸) 할 일

**1단계: 바로 할 것**
1. ✅ 이슈 #2 구현 완료 댓글 + 닫음 (2026-12-18)
2. ✅ Runner 기본 1대로 (cicd 03-runner `runner.count` 기본 1, 2026-12-18)
3. ✅ `legacy/` 정리: 현재 파일에서 삭제 (2026-12-18). **git 이력에서 지울지는 결정 대기** (이력 재작성 + 강제 push 필요)
4. ✅ EC2를 코드 하나(`ec2-app`) + CSV로 (2026-12-18 구현·push, mock 테스트만, **실계정 확인 전**)
5. ✅ EC2 용도별 서브넷 `Use-ec2-<용도>` → `Use-ec2` (4와 같이 구현)

**2단계: 구조 정리 (결정 필요)**

6. 단순화 ⑤: 쓰지 않을 선택형 빼기 (06 CA·Karpenter·Istio·Kyverno·KEDA, 03-opensearch. WebIDE는 4번에서 CSV 예시가 되므로 제외)
7. ✅ 단순화 ③ 입력 방식: **지금대로 유지** (tfvars·CSV 둘 다, 사용자 결정 2026-12-18)
8. ✖ 단순화 ② deploy·cicd 중복 공용화: **안 함** (2026-12-18). 비교 결과 backup만 완전히 같고, 00-bootstrap(deploy_mode·로그 구독 기본값)·network-base(deploy: Resolver inbound·ekscp·환경별 CSV / cicd: TGW 생성·gitlab·runner)는 각자 기능이 달라 합치면 스위치만 늘고 두 repo 버전이 묶임
9. ✖ standalone 06 관리용 이미지 `mgmt/`: **안 함** (2026-12-18). 사람이 저장소를 만들고 주소를 직접 적으므로 의미 작음, 접두어는 사이트가 정함 (앱은 07 `svc/`라 이미 나뉨)
10. ✖ 단순화 ④ SG 처리 공용화: **안 함** (2026-12-18). CSV 해석(`sg:`·`pl:`·`cidr:`·`self`, 한도)은 이미 module `_sg_rules_csv` 공용, 남은 차이는 모듈별 기본 규칙이라 효과 작고 규칙 재생성 위험

**3단계: 운영 준비**

11. 운영 보호: prd 승인(protected environment), 태그 규칙, module 버전 고정, 이중화 conftest
12. CI/CD 모드인데 06 `image_registry`가 Runner 계정이 아니면 plan 경고 (선택)
13. 06 mgmt 노드 크기 안내 (켜는 구성요소별 requests 합)
14. 06 작은 개선: istiod·gateway 노드 분산, Karpenter 노드 Name 태그, Kyverno 제외 namespace

**4단계: 실계정 검증 (2·3단계 코드가 모이면 한 번에)**

15. 07 앱을 B ECR `svc/app/...`에서 받는지, Kyverno 허용 목록에 B `svc`
16. B 00이 49개인 이유 확인
17. Backup 새 유형 이름(`BackupExternal-*`)을 모듈 기본값에
18. 단순화 뒤 plan 변경 0 확인 (state 이동 검증)

**5단계: 큰 기능 (설계부터)**

19. Identity Center + Keycloak (아래 "2026-12-17 2차" 보류 1)
20. Argo CD (19와 연결, 아래 "2026-12-14 7차")
21. 06 남은 선택형: External Secrets, Prometheus·Grafana
22. internal → private NAT 경로, 폐쇄망 프록시 egress 실계정 확인

**언제든**

23. PC hosts 파일 `gitlab.cicdtest.iac.internal` 줄 2개 지우기 (관리자 권한)

## 작업 현황
- **2026-12-18 3차 (할 일 4·5: EC2 `ec2-app` + CSV, 용도별 서브넷 구현, mock 테스트만, 실계정 확인 전)** — 설계 `03-compute/DESIGN-ec2-app.md` (사용자 승인 "네"), module repo 같이
  - 입력: `03-compute/src/` 시트 5개 `servers.csv`(필수, 헤더만 = 서버 없음)·`purposes.csv`(ALB·자동 확장)·`volumes.csv`·`sg_rules.csv`(purpose 열 + app·acc·alb)·`policies.csv`, 가이드 `src/README.md`, 예시 `*.example.csv`. `ec2_input = "csv"(기본) | "tfvars"`(`ec2_servers`·`ec2_purposes`·`ec2_volumes`·`ec2_sg_rules`·`ec2_policies`, 칸 이름 = CSV 열). 환경별 파일 `deployment/csv-file`
  - 검사: module repo `module/_ec2_app_csv` (오류에 `servers.csv 3행` 위치) → 03-compute `inputs.tf` output `ec2_input_check` precondition. SG 행 오류(`common` 줄, 없는 용도, ALB 없는 용도의 alb 줄)도 같은 곳
  - `deployment/ec2-app` (새, `ec2-was`·`ec2-webide` **삭제**): 용도마다 `module.ec2_app["<용도>"]`, 서버 여러 대(`no`), 서버마다 AZ·사양·디스크·key pair·백업·주말 중지, ALB 대상 = 모든 서버, 자동 확장(확장 서버 주말 중지 뺌). 서브넷 `Use-ec2-<용도>` → `Use-ec2`/ec2-common 자기 서브넷
  - `deployment/ec2-common`: 용도별 SG(`purpose_sgs` → `<np>-sg-<p>-01`·`<p>acc-01`·`<p>alb-01`)를 먼저 만듦 (용도끼리 `sg:<용도>.<sg>` 참조), `project_access`(사이트 전체, 기본 false, 운영 모드면 빠짐) 수행사 SSH를 공통 SG에. 옛 용도별 접근자 SG·ALB 접근 SG 제거
  - 01-network: `purpose_subnets` use에 `ec2-<용도>` 허용 (NAT·S3 경로 포함)
  - **설계와 달라진 것 (Claude 판단, 설계 문서 13장, 사용자에게 보고함)**: ① `common` 규칙은 `deployment/ec2-common/src/sg_rules.csv` 그대로 (04-eks eksadm도 읽음) ② ALB 예시 `cidr:0.0.0.0/0`은 CSV가 막아 `pl:corp`로 ③ ALB 허용 대역: alb 인바운드 줄이 있으면 그 줄만, 없으면 기본(내부 VPC+사내망, 외부 0.0.0.0/0) ④ ALB → 서버 아웃바운드는 app SG 참조 ⑤ 태그 서브넷이 없으면 ec2-common 자기 서브넷 유지 (설계: plan 에러) ⑥ tfvars 모드 빈 `ec2_servers` 허용 ⑦ `az` 비우면 첫 AZ
  - 테스트: 03-compute 20, 01-network 12, 사이트 `tests/` 79 (ec2-was·webide run을 ec2-app·helper run으로 바꿈), `nested_checks.sh` 4, 회귀 02-efs 11·02-shared 13·03-cache 15·03-database 46·04-eks 23·05-eks-node 24 모두 통과
  - 문서: 03-compute README·`src/README.md`, `deployment/ec2-app/README.md`, ec2-common README, network-base README(use 목록), NAMING.md(EC2 용도 SG), 루트 README, `DESIGN-ec2-asg.md`(대체됨 표시)
  - **배포된 사이트 영향**: module 주소·SG 이름이 바뀜 (`module.ec2_was` → `module.ec2_app["was"]` 등) → 서버 재생성. 지금은 배포된 사이트 없음
  - **커밋·push함 (2026-12-18, 사용자 요청)**. **다음**: 실계정 확인 (00 → 01 → 02-shared → 03-compute, 약 1시간 30분: CSV 서버 2용도, `Use-ec2-<용도>` 서브넷, ALB, 자동 확장 최초 이미지, 마운트·Agent `DISK_MAP`) → 할 일 6번
  - **인수인계 (2026-12-18 마감, 다른 환경에서 이어 감)**: 커밋 module `794d1c1`, deploy `2918927`
    1. 시작: 세 repo `git pull` (브랜치 `tf1.17-aws6_mgkim`). test-iac 서버를 켜고(꺼져 있으면 사용자에게 요청) 서버 `~/iac/` module·deploy도 pull. **서버에서는 push 안 함**, 시험 tfvars·CSV는 서버에서만 만들고 커밋 안 함
    2. 시험 값 (서버): 01-network `purpose_subnets`에 `use = ["ec2-was"]` 서브넷 하나 (나머지 용도는 `Use-ec2` 대체 경로 확인용), 03-compute `src/*.csv`에 용도 2개(예: was 서버 2대 + ALB + 자동 확장 최초 이미지 + 볼륨 마운트, webide 1대), 용도끼리 `sg:<용도>.<sg>` 참조 1줄. **CSV 하나는 Excel로 저장**해 BOM·`TRUE`/`FALSE` 확인
    3. 순서: 00 → 01 → 02-shared → 03-compute apply → 다시 plan 변경 0
    4. 확인: 서버별 서브넷(`Use-ec2-was` / `Use-ec2`), 서버마다 마운트·fstab, CloudWatch Agent 디스크 지표(`DISK_MAP`, `cwagent_setup.sh`는 `bash -n`만 해 봄), ALB 대상 그룹에 서버 전부 healthy, 자동 확장 최초 이미지(AMI) 생성, SG 교차 참조 규칙
    5. 결과는 이 파일·`03-compute/DESIGN-ec2-app.md` 상태 줄에 기록 → 전체 destroy (03 → 00 역순) → 남은 리소스 확인 → test-iac 중지
    - 삭제 금지: A IAM 정책 `NdsManagingPolicy`·`NdsOperatingPolicy`·`sts`, test-iac 인스턴스·EIP·기본 VPC·역할 `role-terraform-iac`. 서버로 파일을 `git archive`로 보낼 땐 `core.autocrlf=false`
- **2026-12-18 2차 (할 일 목록 정함 + 1~3 처리)** — 위 "할 일 목록"
  - 이슈 #2: 구현 내용·실계정 결과 댓글 후 닫음 (completed)
  - `legacy/` 삭제 (현재 파일만, README·이 파일 구조 설명 줄도). 이력에는 남아 있음 → 이력 삭제는 결정 대기
  - cicd Runner 기본 1대 (cicd repo 작업 현황)
  - 단순화 ①·EC2 용도별 서브넷은 사용자 보류
- **2026-12-18 (07 앱 레지스트리 기본값 = 이 계정 ECR `svc`, mock 테스트만, 실계정 확인 전)**
  - **사용자 결정**: 앱 이미지 저장소 접두어 **`svc`** (관리용 `mgmt`와 짝) → 저장소 `svc/app/<서비스>/<이름>` (07 입력 형식 `app/<서비스>/<이름>:<태그>` 그대로). 앱은 각 서비스 계정 ECR
  - 07: `image_registry` null이면 **이 계정 ECR `<계정>.dkr.ecr.<리전>.amazonaws.com/<app_repository_prefix>`** (새 입력 `app_repository_prefix` 기본 `svc`). 전에는 06 계약 레지스트리를 따라가서 CI/CD 구성이면 앱도 중앙 ECR(`mgmt/app/...`)로 갔음 (12-17 시험 demo 2개). "레지스트리 없음" 오류 제거. 테스트 19 통과 (새: 기본 svc·접두어 변경, `no_registry_blocks` 대체, 비 ECR 시험 run은 07 `image_registry` 직접 넣음)
  - 06 Kyverno `restrict-registries` 허용 목록에 **이 계정 ECR `svc` 자동 추가** (`local.kv_app_registry`, 07 기본과 같음. 접두어를 바꾸면 `allowed_registries`). 안 하면 CI/CD 구성(image_registry = 중앙 `mgmt`)에서 앱이 Audit 위반·Enforce 거부. 테스트 33 통과
  - 문서: 07 README·tfvars 예시, 06 README 121·315줄, CHECKLIST 2·3·4장 (06 = 중앙, 07 = B ECR `svc`)
  - 실계정 확인 필요: B ECR `svc/app/...`에서 07 앱 pull, Kyverno 정책 허용 목록
- **2026-12-17 3차 (DNS 전달 자동화 실계정 통과 + 중앙 ECR 구현·실검증 + destroy 정책·보안 검사 빼기, A·B 전체 destroy 완료, test-iac 중지)** — 세 repo 같이 (module 변경 없음)
  - **사용자 결정: 레지스트리** — CI/CD 구성(`deploy_mode` with_cicd·service)이면 관리용 이미지(06)는 **DevOps 중앙 ECR**(교차 계정 pull), CI/CD 없는 standalone은 **자기 계정 ECR**. cicd 저장소 접두어 **`mgmt/<출처>/...`** (예: `mgmt/ecr-public/eks/...`, 출처를 경로에 남김). **앱 이미지(07)는 각 계정에** 둠. 07 레지스트리를 프로젝트 이름 접두어로 바꿀지는 **결정 대기** (사용자 "우선 현안 유지")
  - `deployment/ecr-image-check`: 같은 리전의 **다른 계정 ECR도 확인** (`aws_ecr_images` `registry_id`). 출력 `same_ecr`·`cross_ecr`·`checked`. 06·07은 `checked`로 확인 여부 판단 (check `images_not_verified`, 출력 `verified`). 테스트 06 33·07 18 (07 새 2: 다른 계정 중앙 ECR 확인·태그 없으면 막음). 06 README 레지스트리 규칙, CHECKLIST 2·3·4·6장
  - **사용자 요청: destroy 때 정책·보안 검사 빼기** → `.gitlab-ci.yml` `.not-on-destroy`(웹 `ACTION = destroy`면 `tf-policy`·`tf-security` 안 만듦), `tf-apply` needs = plan·policy·security, `tf-destroy` needs = plan. ci/README. CI Lint 통과, 실제 #14 destroy에서 check → plan → destroy 3개만 실행 확인
  - **실계정 결과** (A = DevOps, B = service, 필요한 단계만 배포. 사용자 "멀티 어카운트는 필요한 리소스만")
    - A cicd 00 45 · 01 109 · 02-registry 90 · 02-gitlab 131 · 03-runner 18 (**Runner 1대: 시험 tfvars만**, 코드 기본 2 그대로)
    - B 00 49 (지난번 47: 로그 구독 기본 켬·deploy 파라미터로 추정, 미확인) → GitLab #1~#6: 01 83 · 02-shared 36 · 04 77 · 05 50 · 06 44 · 07 5
    - **DNS 전달 자동화 통과**: B 04 `dns-forward` 파라미터(도메인 + inbound IP 2) → RAM 공유 → A 초대 수락 → cicd 01 `dns_from_sites`가 **ARN으로 읽음**(8개) → 규칙 도메인·IP 일치, 다시 plan 변경 0
    - **중앙 ECR 통과**: B 컨테이너 이미지 출처 A 중앙 ECR 28 (demo 2, istio-system 9, keda 4, kube-system 4, kyverno 9) · AWS addon 레지스트리 100 · B ECR 0. ImagePull 오류 없음, 노드 5 Ready, Pod 89 Running. **노드 역할 KMS 권한 추가 불필요** (`kms:ViaService`로 충분). 06·07 다시 plan(#7·#8) 변경 0
    - 파이프라인 이름 화면 확인 (`apply · dev · 01-network (auto)`, `DESTROY · dev · 07-eks-app (auto)`), destroy job `tf-destroy`
    - 시험 중 문제 (코드 무관): 02-registry 시험 CSV와 tfvars에 같은 저장소 → 시험 CSV에서 tools 줄 뺌. eksadm kubectl 없어 B 도구 버킷 임시 업로드
  - **destroy**: B 07 5 · 06 44 · (cicd 01 `dns_from_sites` 비움 8) · 05 50 · 04 77 · 02-shared 36 · 01 83 · 00 49 → B Backup 리전 설정 CLI 복원(원래 값과 같음) → A cicd 03-runner 18 · 02-gitlab 131 · 02-registry 90(중앙 ECR 이미지 포함) · 01 109 · 00 45. 남은 리소스: **A = test-iac·EIP·볼륨, IAM 정책 3, AWS 관리 EventBridge, Backup `Default`뿐 / B = 다른 사람 것뿐** (태그 조회 후 ID별 실제 조회까지 확인, KMS 키는 삭제 대기). B 계정 공통 설정 원래 값과 같음. **test-iac 중지**
  - 서버(커밋 안 함): `~/destroy-1217b.sh`(B), `~/destroy-1217c.sh`(A), `~/v1217*.sh`, `~/import-a.sh`, `~/glpush-1217/`, cicd tfvars 원래대로(멀티 값 `*.multi-1217`). PC hosts `gitlab.cicdtest.iac.internal` 줄 2개 남음 (관리자 권한으로 지울 것)
  - **다음**: (07 앱 레지스트리 → 2026-12-18 `svc`로 결정·구현) → (선택) CI/CD 모드인데 `image_registry`가 Runner 계정이 아니면 plan 경고 → 단순화 후보 결정(4차) → 보류 1·2(Identity Center·Keycloak, EC2 용도별 서브넷) → 이슈 #2 댓글 → 운영 보호 → Argo CD 결정
- **2026-12-17 2차 (보류 항목 기록, 코드 변경 없음, 사용자 결정 대기)**
  - **보류 1: Identity Center 구성 + 고객 IdP가 없으면 Keycloak 연동** (사용자 제기). 현재 코드 없음 (legacy는 기존 Keycloak을 Web IDE OIDC에 쓰던 흔적뿐)
    - 조건: 조직(Organizations) Identity Center는 관리 계정(또는 위임 관리자) 필요. 계정 단위 인스턴스로는 AWS 계정 접근(permission set) 불가 → Organizations 없거나 관리 계정 못 쓰면 **IAM SAML 연동**(계정마다 `aws_iam_saml_provider` + 역할, 전부 Terraform 가능)
    - Identity Center 쪽 주의: 외부 IdP 연결은 콘솔 수동일 가능성 큼 (**API 지원 여부·위임 관리자 범위 AWS 문서 확인 필요**), Keycloak은 SCIM 송신 기본 없음 → 사용자·그룹 CSV → Terraform `identitystore` (Claude 추천) 또는 SCIM 플러그인, EKS access entry는 `AWSReservedSSO_<권한>_<임의값>` 역할 조회 필요
    - Keycloak 위치 Claude 추천: DevOps 계정(cicd repo), EC2(또는 컨테이너) + RDS PostgreSQL + 내부 HTTPS 인증서. SAML은 브라우저 경유라 폐쇄망 가능(AWS → Keycloak 직접 연결 불필요). 서비스 EKS 위는 비추천(클러스터 장애 = 로그인 불가). **비상 경로(IAM 역할, 예: role-terraform-iac) 유지**
    - 연관: Argo CD 관리형 Capability는 Identity Center 필수 → Argo CD 결정과 같이
    - **정할 것**: ① Organizations 있는 고객만 가정 / IAM SAML도 지원 ② Keycloak 위치·실행 형태 ③ 사용자 등록(CSV→Terraform / SCIM 플러그인) ④ Keycloak 사용 범위(AWS 로그인만 / GitLab·Dashboards·앱까지)
  - **보류 2: EC2 용도별 서브넷 분리** (사용자: was·webide를 나눈 원래 의도는 서브넷을 따로 두려는 것). 현재는 둘 다 `Use-ec2` 같은 서브넷. Claude 제안: `Use-ec2-<용도>` → 없으면 `Use-ec2` → 둘 다 없으면 plan 에러 (eksadm `Use-eksadm` → `Use-ec2`와 같은 방식), ALB도 `Use-alb-<용도>`. 단순화 1번(ec2-was·webide 한 모듈로)과 같이 결정
- **2026-12-17 (DNS 전달 값 자동화: cicd가 서비스 04-eks 값을 Parameter Store에서 읽음, mock 테스트만, 실계정 확인 전)** — 세 repo 같이
  - **사용자 결정 (A안)**: DNS 전달은 cicd 영역 유지. 손으로 옮겨 적던 `dns_forwards`(EKS endpoint 이름·inbound IP) 대신 서비스 사이트가 값을 남기고 cicd가 읽음. 비교한 B안(서비스가 outbound·규칙을 만들고 RAM 공유)은 사이트마다 outbound 비용, 클러스터 재생성 시 cicd apply는 두 안 모두 필요 → A안
  - module: `aws-ssm-parameter-workload`에 `tier`(기본 Intelligent-Tiering, 공유용 Advanced), 출력 `arns`
  - deploy 00-bootstrap: `/iac/_account/00-bootstrap/deploy` = `{ mode, runner_account_id }` (`local.deploy_info`, standalone은 runner null). 테스트 42 통과
  - deploy 04-eks `dns_forward.tf`: 조건 = deploy mode `with_cicd`·`service` + 01 `resolver_inbound_ips` 있음 → `/iac/<site>/04-eks/dns-forward`(Advanced, String) = `{ domain = endpoint 소문자, target_ips, cluster }`. `service`면 RAM `<np>-ram-dnsfwd-01`로 Runner 계정에 공유. 출력 `dns_forward`(parameter, shared_to, reason). 테스트 23 통과 (새 4: standalone 없음, service 공유, with_cicd 공유 없음, inbound 없으면 없음)
  - cicd 01-network: 새 입력 `dns_from_sites { <이름> = { site, account_id } }` → 같은 계정은 경로, 다른 계정은 ARN(`arn:aws:ssm:<리전>:<계정>:parameter/iac/<site>/04-eks/dns-forward`)으로 읽어 `dns_forwards`(직접 적는 EKS 외 도메인용으로 유지)와 합침, 같은 이름은 막음. 테스트 23 통과 (새 4)
  - 문서: 04 README "DNS 전달 값", cicd 01 README "DNS 전달", CHECKLIST 5장(`dns_from_sites`, **A에서 RAM 초대 수락**)·6장(04 지우기 전에 `dns_from_sites`에서 빼고 cicd 01 apply), cicd tfvars 예시
  - 확인: fmt, validate(04·cicd 01), 사이트 `tests/` 81 통과, nested_checks 통과
  - **실계정 확인 필요**: ① Terraform `data "aws_ssm_parameter"` `name`에 **ARN을 넣어 공유 파라미터를 읽는 것** (AWS 문서는 ARN 필수라 하지만 provider 문서에 명시 없음) ② RAM 공유 초대·수락 ③ 클러스터 재생성 후 cicd 01 apply로 규칙 교체
  - 다음: 실계정 확인 (멀티 계정 A·B) → 단순화 결정(4차) → 중앙 ECR
- **2026-12-16 4차 (단순화 후보 목록, 코드 변경 없음, 사용자 결정 대기 → 다른 환경에서 이어서 검토)**
  - 실제 비교로 만든 목록 (줄 수는 `.tf` 기준). **A. 같은 코드 두 벌 (동작 그대로)**
    1. `deployment/ec2-was` ↔ `ec2-webide` **사실상 같음** (각 1,522줄, 차이는 variables.tf 기본 이름 1줄 + src 예시·README) → 한 모듈(예: `ec2-app`)로, 03-compute가 두 번 호출. module 주소(`module.ec2_was`·`module.ec2_webide`) 그대로라 **state 이동·재생성 없음**. 위험 최저·효과 최대 (약 1,500줄)
    2. 00-bootstrap deploy ↔ cicd 약 1,100줄 거의 같음 (`kms.tf`·`versions.tf` 동일, 나머지 파일 차이 2~38줄, deploy에만 `deploy_mode`·계정 기본 설정 항목 추가) → 공용 조합. 리소스가 모듈 안으로 → **`moved` 필요**. **공용 위치 결정 필요** (module repo / cicd가 deploy repo 조합을 git 주소로 참조)
    3. `deployment/backup` deploy ↔ cicd **완전히 같음** (244줄), `network-base` 약 1,500줄 중 약 100줄 차이 (cicd TGW·Resolver outbound, deploy ekscp·rslvin) → 2번과 같은 방법·위치
    4. SG 규칙 CSV 처리 `sg.tf` 9개 모듈 비슷 (합계 838줄: ec2-common/was/webide/eksadm, rds-core, aurora-core, cache-core, efs-core, eks-common, 모듈끼리 차이 52~136줄) → 공용 조합(예: `sg-csv`). SG 규칙 주소 이동 `moved` 많음, **틀리면 규칙 재생성 = 잠깐 통신 끊김** → 마지막에
  - **B. 입력 경로 두 가지**: 5. 목록형 입력이 tfvars 맵 + CSV 둘 다 (02-efs·02-s3·03-cache·03-database·04-eks·05-eks-node, CSV 로더 합계 602줄 + 합치기·키 중복 검사 + 테스트) → CSV 하나(Excel 고객 합의용) / tfvars 하나. 키 같으면 state 그대로, 주니어 사용법 바뀜 → **사용자 결정**
  - **C. 실행 안 하는 코드·선택형**: 6. `legacy/` 3,379줄 (실행 안 함, 공개 repo에 실제처럼 보이는 계정 ID·TGW ID·대역 = 기존 결정 대기 항목) → 삭제 + 이력까지 지울지 / 7. 둘 다 지원하는 선택형: 06 CA ↔ Karpenter(둘 다 실검증), 03-opensearch·WebIDE·Istio·Kyverno·KEDA는 사이트 사용 여부 → **사용자 판단**
  - 그대로 두기 추천: `common_variables.tf` 12단계 복사(각 102줄, 동일. 단계끼리 변수 공유 불가, 링크는 Windows 불편), DB 엔진별 입구 모듈(rds-mysql/mariadb/postgres·aurora-*, 서로 8줄 차이), `with_cicd`(고객 구성 있음, 사용자 확인)
  - Claude 추천 순서: 1 → 6 → 2·3(위치 결정 뒤) → 5(입력 방식 결정 뒤) → 4(마지막). 7은 결정되면 언제든
  - **정할 것**: ① 1번부터 진행할지 ② 2·3 공용 위치 ③ 5 입력 방식(CSV / tfvars / 지금처럼 둘 다) ④ 6 legacy 삭제·이력 ⑤ 7 뺄 선택형
  - 다음(3차에서 이어짐): 단순화 결정 → 중앙 ECR 구현·검증 → Runner 2대 줄일지 → 이슈 #2 댓글 → 운영 보호. Argo CD 결정도 대기 (2026-12-14 7차 항목)
- **2026-12-16 3차 (A·B 전체 destroy 완료 + 파이프라인 이름·job 분리 + 로그 구독 기본 켬, test-iac 중지)** — 세 repo 같이
  - **전체 destroy (사용자 "리소스는 꼭 다 지우고 없는 것도 확인")**: 서버 `~/destroy-all-1216.sh` 한 번에 끝남 (07:40~09:14, 실패 없음)
    - B GitLab auto destroy #23~#34: 07 5 · 06 44 · 05 51 · 04 73 · 03-opensearch 9 · 03-cache 23 · 03-database 37 · 03-compute 46 · 02-efs 12 · 02-s3 9 · 02-shared 36 · 01 83 → B 00 47 (서버 `svc`) → B ECR `svctest/` 27개
    - A cicd 03-runner 19 · 02-gitlab 131 · 02-registry 5 · 01 117 (TGW·Resolver·RAM 공유) · 00 45
    - 남은 리소스(`~/left2.sh <접두어>`, `AWS_PROFILE`로 계정 선택: EKS·EC2·VPC·EIP·NAT·TGW·RAM·Resolver·존·볼륨·AMI·스냅샷·ELB·RDS·캐시·EFS·AOSS·Lambda·SQS·SSM·Secrets·S3·ECR·로그·역할·정책·인스턴스 프로필·OIDC·KMS 별칭·EventBridge·Scheduler·Backup·CloudTrail·알람·vpce·SG·계정 공통 설정): **A = test-iac·EIP·볼륨, IAM 정책 3개, AWS 관리 EventBridge 규칙, Backup `Default` 볼트뿐. B = 다른 사람 것만** (ejkim VPC, CloudTrail `management-events`, LakeFormation RAM 공유, Directory SG, 2021년 EFS 자동 백업 볼트·플랜, IAM 정책)
    - **B 계정 공통 설정 비교** (`~/svc/b-account-before.txt`): EBS 기본 암호화 false·키 `aws/ebs`, IMDS, S3 PAB 없음, CloudTrail 원래대로. **Backup 리전 설정은 destroy해도 안 돌아옴** (Terraform `aws_backup_region_settings`가 state에서만 뺌, 모든 유형 켬으로 남음) → CLI `update-region-settings`로 원래 값 복원 (유형 이름이 바뀜: `RedshiftServerless` → `Redshift Serverless` 등). CHECKLIST 6장에 추가
    - 서버: cicd tfvars 원래대로(`*.pre-multi` → test.tfvars, 멀티 계정 값은 `*.multi-1216`), `/etc/hosts` `# iac-gl` 줄 지움, `~/glview.sh down`. **test-iac 중지**
  - **사용자 요청: 파이프라인에서 apply·destroy 구분** → `.gitlab-ci.yml` `workflow:name` (웹 실행 `<ACTION> · <ENV> · <STAGE> (<APPLY_MODE>)`, destroy는 `DESTROY · …`, MR은 `MR !<번호>: <제목>`) + job을 `tf-apply`·`tf-destroy`로 나눔 (공통 `.tf-run`, 같은 `resource_group`). 테스트 GitLab CI Lint 통과, **실제 화면 확인은 다음 실계정 검증 때**. ci/README
  - **로그 구독 (이번 B 배포에서 빠짐 = 시험 tfvars 누락)** → **사용자 결정: 기본 켬**. 사이트 00 `enable_log_subscription` 기본 null = 배포 방식 따름 (standalone·service 켬, with_cicd 끔: 같은 계정 cicd 00이 구독, 둘 다 켜면 이중 전송). `deploy_mode` 출력 `manages.log_subscription`. cicd 00은 기본 true. 테스트 00-bootstrap deploy 42·cicd 34 통과. README·tfvars 예시·CHECKLIST 1장
  - **할 일로 남김 (사용자 "우선 할일로")**: **관리용 이미지를 DevOps 중앙 ECR에** (사용자 고민: 이미지 일관성 → Claude 추천 중앙)
    - 추천 ① 교차 계정 직접 pull (cicd 02-registry가 이미 설계: 저장소 정책에 `service_accounts` root, KMS `kms:ViaService`). 선택 ② 중앙 원본 + ECR 교차 계정 복제 (런타임 의존 없음, prd 분리용)
    - 보완 1: `deployment/ecr-image-check`가 같은 계정만 확인 → `registry_id`로 다른 계정 ECR도 확인해 plan에서 막기 / 보완 2: CMK 저장소 교차 계정 pull에 노드 역할(05·Karpenter) `kms:Decrypt` 필요한지 실계정 확인 / 보완 3: 폐쇄망 ECR endpoint 정책을 제한한 사이트는 A 계정 허용 (CHECKLIST)
    - cicd `02-registry/src/repositories.csv`에 06 경로(`ecr-public/…`, `k8s/…`, `docker-hub/istio/…`, `ghcr/…`, `charts/…`) 추가. 06 helm 토큰은 이미 `registry_id = ecr_account`
    - 검증: A 02-registry 반입 → B 06·07 `image_registry` = A → B ECR 없이 Pod 정상
  - **사용자: "코드가 점점 복잡해지네"** → destroy 뒤 단순화 후보 목록을 만들기로 (코드 바꾸기 전 목록·영향 먼저). **with_cicd는 실제 고객 구성이 있어 유지** (사용자 확인). 후보: ① 00-bootstrap deploy·cicd 중복 (공용 조합) ② 단계 입력 tfvars·CSV 두 경로 ③ 쓰지 않을 선택형
  - **다음**: 단순화 후보 목록 → 중앙 ECR 구현·검증 → Runner 2대(AZ 이중화) 줄일지 → 이슈 #2 댓글(구현 완료) → 운영 보호(protected environment, 태그, module 버전 고정, 이중화 conftest). PC 정리: hosts `# iac-gl` 줄(관리자 권한 필요)
- **2026-12-16 2차 (ENV 파이프라인 실계정 확인 + 멀티 계정 01~07 실검증 성공, B 환경 유지 중)** — 세 repo 같이
  - **ENV 파이프라인 (계정 A, 테스트 GitLab #1~#7)**: dev 01 apply(state `dev/01-network`, 태그 Environment=dev, 로그 "naming.env 확인") / dev 02-s3 auto + `auto_apply=false` → apply job이 Terraform 전에 거부, plan은 `buckets.dev.csv`만(`devonly` 버킷) / prd(계정 naming.env=dev) plan 멈춤 / stg(다른 계정 ID) plan 멈춤 / `auto_apply=true` 후 auto apply·destroy 성공 → **모두 통과**. iactest(A) 02-s3·01·00 삭제 완료
  - **테스트에서 찾은 버그 (수정·push)**: ① `ci/pipeline.sh` check job `[ -d tests ] && terraform test || true`가 **테스트 실패를 가림** (전부터 있던 버그) → `if`로 ② 단계 테스트가 사이트 `src/*.csv`를 읽어 CSV 넣은 사이트에서 실패 (02-s3 `no_buckets_by_default`) → 02-efs·02-s3·03-cache·03-database·04-eks·05-eks-node 테스트 파일에 `<x>_csv = ""` (05 `addons.csv`는 기본 파일이라 그대로). CSV 넣은 상태로 6단계 통과, GitLab #5 check 14개 통과
  - **사용자 결정**: cicd(A)는 유지, iactest만 삭제 → **멀티 계정** (A = DevOps, B = 서비스). B 사이트 00 `deploy_mode = "service"`, 계정 공통 설정은 **service 기본값(모두 관리)** (B에 다른 사람 VPC·CloudTrail 있음을 알리고 사용자가 고름), 범위 **01~07 전체**, **끝나면 B 환경 유지** (사용자가 확인)
  - **멀티 계정 결과**: B 00(서버 `svc` 프로필, 47) → cicd 01 `service_accounts=[B]`(TGW RAM 공유) → cicd 03-runner `execution_role.arns=[B 역할]` → GitLab Runner(A) → B: 01 83 · 02-shared 36 · 02-s3 9 · 02-efs 12 · 03-compute 2(→ WAS·WebIDE 켜고 44) · 03-database 37 · 03-cache 23 · 03-opensearch 9 · 04 73 · 05 51 → cicd 01 `dns_forwards`(B EKS → B Resolver inbound) → 06 44 · 07 5 → 06·07 plan **변경 0**. 노드 5 Ready, Pod 89 Running, 07 앱 Istio NLB 경유 200 (sidecar 2/2)
  - **발견: TGW RAM 초대가 B에서 `PENDING`** (같은 조직이어도 RAM 조직 공유가 꺼져 있으면 수락 필요. README의 "같은 Organization이면 수락 없음"은 틀림) → CLI로 수락해 진행. **사용자 결정: 코드 대신 배포 전 체크리스트** → 새 `CHECKLIST.md` (정할 것, A·B 작업, 파이프라인 설정, 단계 사이, 지울 때) + README 수정 (push)
  - 테스트 환경 문제 (코드 무관): 이 PC `git archive`가 CRLF → 서버 스크립트 깨짐 (`core.autocrlf=false`로 보낼 것), 병렬 init이 `TF_PLUGIN_CACHE_DIR` 경합, `~/glpush-1215.sh`가 끝날 때 `/etc/hosts` GitLab 줄을 지움
  - **지금 떠 있는 것**: A cicd 전체(GitLab·Runner 2대·TGW, `dns_forwards` B 클러스터), B svctest 00~07 전체(이름 `ts-svc-dev-an2`). PC hosts `# iac-gl` 줄 + PC 443 → test-iac SSH 터널 + 서버 `~/glview.sh`(GitLab 접속), root 비밀번호 파일은 scratchpad. test-iac 켜짐
  - 서버(커밋 안 함): `~/svc/`(B 작업 사본, 00 로컬 state, `b-account-before.txt` = B 계정 공통 설정 원래 값), `~/glpush-1216/`(테스트 GitLab push 사본: `config/accounts.csv` dev = B), `~/run-svc.sh`, `~/import-svc.sh`(B ECR `svctest/` 27개), `~/multi-1216.sh`·`multi-1216b.sh`, `~/glneg-1216.sh`, `~/gltrace.sh <파이프라인>`, cicd `~/cicd-test`(새 사본, 옛것 `~/cicd-test.bak-1215`, tfvars `*.pre-multi`), deploy·module 옛 변경은 git stash `pre-1216*`
  - **다음**: 사용자 확인 후 → Runner 2대(AZ 이중화, 서버당 동시 4)를 줄일지 결정 → B destroy(07→01 파이프라인, 00 서버) + B 계정 공통 설정 원래 값과 비교 + B ECR 정리 → cicd 쪽 B 빼기 → 이슈 #2 댓글
- **2026-12-16 (이슈 #2 구현: 환경 dev·stg·prd ↔ 계정 매핑 + 파이프라인 ENV + CSV 환경별 파일, mock·validate만, 실계정 확인 전)** — 사용자 결정 "config/accounts.csv 하나 + ENV 하나 + 파일 이름 규칙"
  - `config/accounts.csv` (열 `env,account_id,region,role_name,state_bucket,auto_apply[,memo]`, 머리글로 찾음, 고객 GitLab에만. 공개 repo는 `config/accounts.example.csv` 가짜 ID). `config/example/site.env` 삭제, 환경 폴더 `config/<환경>/<단계>.tfvars`·`policy.json`. 문서 `config/README.md`
  - `.gitlab-ci.yml`: `SITE` → **`ENV`** 드롭다운(dev·stg·prd), `resource_group: apply-$ENV-$STAGE`
  - `ci/pipeline.sh`: `account_row`(awk), `use_env` = role_name assume(비우면 Runner 역할) → 실제 계정 = account_id → 계정 `/iac/_account/00-bootstrap/naming` env = ENV (00-bootstrap 단계는 건너뜀) → `-var environment=$ENV`. state 키 `<환경>/<단계>/terraform.tfstate`. auto는 `auto_apply=true` 환경만. MR 대상: accounts.csv 바뀌면 모든 환경
  - 공통 입력 `environment` 값 **dev·stg·prod → dev·stg·prd** (단계 12개 `common_variables.tf`)
  - 새 조합 `deployment/csv-file`: `<이름>.<환경>.csv` → 없으면 `<이름>.csv`, 모르는 가운데 이름(예: `.prod.csv`)은 plan 막음. 테스트 7개 통과. 단계 CSV 로더(02-efs·02-s3·03-cache·03-database·04-eks·05-eks-node)와 deployment SG·파라미터 CSV(aurora/rds-core, cache·efs-core, ec2-*, eks-common, eks-nodegroup, eksadm-common, network-base prefix list)에 연결, `environment` 변수 전달
  - 확인: fmt, 12단계 validate, **단계 mock 테스트 12개 단계 모두 통과** (01:11, 02-efs:11, 02-s3:14, 02-shared:13, 03-cache:15, 03-compute:13, 03-database:46, 03-opensearch:8, 04:19, 05:24, 06:33, 07:16), pipeline.sh `bash -n`·accounts.csv 파싱 시뮬레이션. **안 한 것**: 실계정 파이프라인
  - **테스트 후 보완 (같은 날)**: 파이프라인이 모든 단계에 `-var environment=`를 넘기는데 00-bootstrap에 변수가 없어 실패할 문제 → 00-bootstrap `environment`(기본 null, 넣으면 dev·stg·prd이고 `naming.env`와 같아야 함 → 계정에 기록하는 naming.env가 ENV와 맞음, 테스트 2개 추가 41개 통과). `use_env`는 accounts.csv 줄이 없으면 바로 멈춤, 00-bootstrap 로그 문구. `tests/` 81개·`nested_checks.sh` 4개 통과, 가짜 aws로 use_env·targets 시뮬레이션 (정상·naming.env 다름·계정 다름·bootstrap 전·00 생략·줄 없음·ENV 오타·tfvars 없음, auto_apply dev true·prd false)
  - 다음: 실계정에서 ENV 파이프라인 확인 (accounts.csv, naming.env 비교, auto_apply 거부) → 멀티 계정 검증 → 운영 보호(protected environment, 태그, module 버전 고정, 이중화 conftest)
- **2026-12-15 3차 (한 계정 with_cicd + GitLab 전체 리소스 배포 실계정 검증 완료, 전체 destroy 완료)** — 세 repo 같이
  - **사용자 결정: 배포 방식 3가지** = 00-bootstrap `deploy_mode` (`00-bootstrap/deploy_mode.tf`, 루트 README "배포 방식")
    - `standalone`(기본, CI/CD 없이 바로 배포) / `with_cicd`(한 계정에 DevOps(cicd repo)와 같이: 계정 공통 설정(EBS 기본 암호화·키, IMDS, S3 계정 PAB, Backup 리전 설정, RDSOSMetrics 로그 그룹, CloudTrail)은 cicd 00이 관리, 항목별 `manage_*`로 덮어쓰기) / `service`(다른 계정 DevOps Runner로 배포: `cicd_runner.account_id` 필수)
    - with_cicd·service: Runner가 assume할 실행 역할 `<np>-role-terraform-01` 생성 (신뢰 = Runner 계정 root + `aws:PrincipalArn` `*-role-runner-01`, 기본 AdministratorAccess)
    - Control Tower용은 **나중에 따로** (deploy 구조가 바뀔 수 있음, 사용자)
    - standalone → with_cicd 전환 시 계정 기본 설정 모듈은 `terraform state rm` 필요 (moved 블록은 `[0]`까지만)
  - 03-compute·04-eks EC2 볼륨에 bootstrap EBS 키 (`kms_key_id`) — with_cicd면 계정 기본 키가 cicd 키라서
  - **CI 수정 (실계정에서 발견)**: ① plan artifacts에 `deployment/*/.build/` (Lambda zip. 없으면 02-shared·03-database apply 실패), `expose_as` 제거 (glob 경로와 같이 못 씀) ② **사용자 요청: `APPLY_MODE` manual(기본)|auto** — auto는 plan·conftest·Trivy 통과 시 바로 apply·destroy, **`config/<사이트>/site.env` `AUTO_APPLY=true` 사이트만** (없으면 apply job이 Terraform 전에 멈춤). ci/README, config/example/site.env
  - **실계정 결과 (계정 A, 테스트 GitLab #8~#29)**: 사이트 00 with_cicd 전환(2 add·1 change·1 destroy) → GitLab으로 01·02-shared·02-s3·02-efs·03-compute·03-database·03-cache·03-opensearch·04·05·06(전체: LBC·CA 대신 Karpenter·Istio·Kyverno·KEDA)·07 apply 모두 성공, 06·07 다시 plan **변경 0**, 노드 5(Karpenter 1), Pod 89 정상, 07 앱 NLB 경유 200·sidecar. 02-shared는 #9 실패 뒤 destroy → 처음부터 다시 apply(#14, 36개)로 깨끗한 배포 확인. auto 모드: 허용 안 된 사이트 거부(#27), 07·06 auto destroy(#28 5개, #29 44개)
  - **이슈 #2 (GitHub)**: CSV가 사이트(환경)별로 안 나뉨 → 검토 중. 추천안: SITE 하나 선택(dev·stg·prd) + `site.env`에 `ENV`·`ACCOUNT_ID` + provider `allowed_account_ids` + 00-bootstrap `naming.env`와 비교(기록은 bootstrap이 처음 한 번, 코드로) + CSV는 `<이름>.<env>.csv` 파일 규칙(또는 env 열). 운영 보호(protected environment 승인, 태그, module 버전 고정, 이중화 conftest)도 같이 정함
  - **남은 destroy 완료 (2026-12-15, 다른 PC에서 인수인계 수행)** — `~/destroy-rest-1215.sh` 한 번에 끝남 (실패 단계 없음, 약 1시간 30분)
    - GitLab auto destroy #30~#39: 05 51개 · 04 73 · 03-opensearch 9 · 03-cache 23 · 03-database 37 · 03-compute 2 · 02-efs 12 · 02-s3 0 · 02-shared 36 (**25분**, Lambda SG) · 01 83
    - 사이트 00 41개 → cicd 03-runner 19 · 02-gitlab 131 · 02-registry 5 · 01 114 (12분) · 00 45 → ECR `iactest/` 27개 삭제 (남은 저장소 0)
    - 남은 리소스(`bash ~/left.sh`): EKS·VPC·볼륨·ELB·SSM·S3·로그·TGW·Resolver endpoint 0, 직접 만든 KMS 별칭·AMI·스냅샷 없음, EventBridge 3(AWS 관리), EC2는 test-iac만
    - `~/glview.sh down`, **test-iac 중지**. PC hosts `# iac-gl` 줄은 넣었던 PC에서 2026-12-16 지움, SSH 터널도 닫힘 → **PC 쪽 정리도 끝** (테스트 GitLab은 destroy돼서 접속 경로 없음)
    - 참고: `~/left.sh`에 실행 권한이 없어 스크립트 마지막 단계는 `Permission denied` → `bash ~/left.sh`로 따로 확인
    - 삭제 금지: 계정 A IAM 정책 `NdsManagingPolicy`·`NdsOperatingPolicy`·`sts`, test-iac 인스턴스·EIP·기본 VPC·역할 `role-terraform-iac`. **계정 B는 사용자가 만든 `role-terraform-iac`만 남김 (사용자 지시)**, B에는 우리 리소스 없음 (2026-12-15 확인)
    - 서버(커밋 안 함): `~/glpush-1215/`(테스트 GitLab push용 사본, 커밋 `33fbf26` 이후 CI 수정·AUTO_APPLY), `~/glflow.sh`(manual 누름)·`~/glauto.sh`(auto)·`~/glpipe.sh <SITE> <STAGE> <ACTION> [APPLY_MODE]`·`~/final-1215.sh`·`~/wc-1215.sh`, `~/.gl-pat`(root PAT), cicd 01 test.tfvars `dns_forwards`(지금 클러스터용)
  - **다음**: 멀티 계정 검증 (A = DevOps, B = service: cicd 01 TGW 공유, 03-runner execution_role.arns에 B 역할, B 사이트 00 PC(`svc` 프로필) `deploy_mode = "service"`, 계정 공통 설정 `manage_*`는 B의 기존 사용 고려해 사용자와 결정) → 이슈 #2 결정·구현 → 06 README·cicd 03-runner README 실계정 기록 보강
- **2026-12-15 2차 (GitLab Runner → EKS 접속 준비: 컨트롤 플레인 routable 서브넷 + Resolver, mock 테스트만, 실계정 확인 전)** — 세 repo 같이
  - 배경: Runner(DevOps VPC)에서 06을 실행하려면 TGW 경로만으로는 부족. ① EKS 비공개 API 주소는 EKS가 클러스터 VPC에만 연결한 비공개 존 → 밖에서 조회 안 됨 (계정 분리해도 같음) ② 컨트롤 플레인 ENI가 기본 내부 대역(100.64, mgmt 칸) → TGW로 닿지 않음. 노드·Pod는 내부 대역 그대로 (Runner는 API 서버에만 붙음)
  - **사용자 원칙**: routable 리소스는 태그로 서브넷을 골라 배치 (위 "설계 원칙")
  - 01-network(network-base): `purpose_subnets` use에 `ekscp`·`rslvin` 추가, 두 용도가 내부 대역이면 plan 막음. 새 입력 `resolver_inbound { enabled, allowed_cidrs }`(기본 꺼짐): Resolver inbound `<np>-rslv-in-01` (태그 `Use-rslvin` 서브넷 → 없으면 transit. vpce 서브넷은 사내망 경로가 없어 안 씀), SG `<np>-sg-rslvin-01` 53 TCP·UDP ← allowed_cidrs(비우면 corp_cidrs + peering), AZ 2개 이상. 계약 `dns.resolver_inbound_ips`, 출력 `resolver_inbound`
  - 04-eks(eks-common): 컨트롤 플레인 서브넷 순서 `Use-ekscp` → `Use-eks-<control_plane_node_group>` → 내부 mgmt 칸. 계약 `cluster.control_plane_source`(ekscp|node_group|internal), check `cp_free_ips`(Use-ekscp 서브넷 빈 IP 6개 미만 경고, AWS 최소 6·권장 16)
  - module repo: `aws-route53-workload/resolver_endpoint`(INBOUND·OUTBOUND), `resolver_rule`(FORWARD + VPC 연결, vpc_ids는 이름 → ID 맵)
  - cicd repo 01-network: 새 입력 `dns_forwards { <이름> = { domain, target_ips } }` → outbound `<np>-rslv-out-01`(태그 `Use-rslvout` → transit), SG `sg-rslvout` 53 → target IP, 규칙 `<np>-rslvr-<이름>-01`(DevOps VPC 연결). 도메인은 클러스터 endpoint 이름마다 (`eks.amazonaws.com` 전체 X), 사이트 비공개 존도 가능
  - 테스트: 01-network 11(새 3), `tests/network_outside.tftest.hcl` 4(새: 거부 3 + 통과 1), 04-eks 19(새 2), 05-eks-node 24, cicd 01-network 18(새 4), nested_checks 통과, fmt 통과. `tests/` 전체는 아래 결과
  - 테스트 계정 적용 예 (서버 test.tfvars, 커밋 안 함): 01 `purpose_subnets.ekscp = { cidrs = { a = "10.227.0.192/28", b = "10.227.0.208/28" }, use = ["ekscp"] }`(지금 비어 있는 .192/26), `resolver_inbound.enabled = true`, `tgw_id`, `corp_cidrs`에 DevOps VPC 대역
  - 다음: 한 계정 GitLab 실검증 (cicd 00 → 01(TGW, VPC 이름·대역 다르게) → 02-registry → 02-gitlab → 03-runner(egress NAT) → 사이트 00 → 01(tgw_id, ekscp, resolver_inbound) → 02-shared → 04(sg_rules.csv Runner 대역 443, admin_role_arns Runner 역할) → 05 → cicd 01 `dns_forwards`(04 뒤 endpoint 이름·inbound IP) → Runner에서 nslookup·06 파이프라인 → destroy)
- **2026-12-15 (7차 LB Controller 필수화 실계정 재확인 통과, 전체 destroy)** — 06 README 12장 "LB Controller 필수화 재확인"
  - 기반 00 → 01 → 02-shared → 04 → 05 (mgmt t3.large 3) → 06을 6차 코드(`c2d4a2b`)로 설치 → 7차 코드(`51c2d50`)로 plan: `moved` 2건 + 6차 주석 `iac/lb-controller` 제거 5건(한 번만) → apply → plan 변경 0 → 06 지우고 새로 설치 44개 한 번에(약 4분) → plan 변경 0 → 07 앱 apply·plan 0·NLB 경유 200 → 전체 destroy
  - 서버(커밋 안 함): `~/verify-1215.sh`, `~/destroy-1215.sh`, 06 `test-p7.tfvars`(p5에서 `lb_controller` 줄 뺌), 05 test.tfvars는 destroy 뒤 원래대로(`test.tfvars.pre-1215`)
  - 다음: Argo CD 결정 (아래 7차), 고칠 것 3(mgmt 노드 크기 안내)·5(작은 것), GitLab에서 06 실행 준비·검증, ⑤ External Secrets·Prometheus·Grafana
- **2026-12-14 7차 (LB Controller 필수화, 2026-12-15 실계정 재확인 통과)**
  - **사용자 결정**: LB Controller는 선택이 아니라 **필수**. 순서는 **depends_on**으로 (Helm 릴리스끼리라 plan 부작용 없음. module·data source에 거는 depends_on은 계속 피함)
  - 06 `lb_controller.enabled` 없앰 (`lbc_on = true`), "gateway인데 lb_controller 꺼짐" 에러 제거. eks-platform `lb_controller` nullable = false, `helm_release.lbc`·`module.lbc_pod_identity` count 제거 + `moved` 블록, CA·Karpenter·istio-base·Kyverno·KEDA에 `depends_on = [helm_release.lbc]` (6차의 `after_lbc` 주석·gateway Service 주석 `iac/lb-controller` 제거)
  - 테스트: 파일 기본값으로 image_registry·network_base·LB Controller 이미지·차트 반입 (모든 run), 06 33개(connects_with_contract에 "06을 켜면 LB Controller 항상" assert), 07 16·04 17·05 24 통과, fmt·nested_checks 통과
  - 문서: 06 README 3장(LB Controller만 필수)·표·9장 순서·12장 문제 6, tfvars 예시, 07 IngressClass 없음 메시지
  - ~~실계정 확인 필요~~ → 2026-12-15 통과 (위)
  - 다음: Argo CD 결정 대기 (아래), 고칠 것 3·5, GitLab 06 실행
  - **Argo CD 검토 (2026-12-15, 사용자 결정 대기, 구현 안 함)** — 정할 것 3가지, Claude 추천:
    - ① 배포 방식: pull(GitOps, Argo CD가 GitLab·ECR에서 가져감) 추천. push(Runner가 helm·kubectl)는 Runner→EKS 비공개 endpoint 경로(TGW·Resolver DNS·cluster SG 443) 필요. 06 자체는 IAM을 만들므로 계속 Runner/작업자 PC에서 Terraform
    - ② 설치 형태: **A. 06 선택형 Helm**(기본 꺼짐, mgmt 노드, `quay/` 이미지, `depends_on = [helm_release.lbc]`, hook은 mgmt) 추천. B. AWS 관리형 Capability는 Identity Center 필수·시간당 과금·VPC 직접 접근 없음(사설 GitLab은 VPC 안 CodeConnections host 우회 필요, 사설 GitLab 지원·서울 리전 미확인) → Identity Center 쓰는 사이트용으로 나중에. C. DevOps 계정 중앙 Argo(hub-spoke)는 Control Tower 단계
    - ③ 경계: Terraform(06) = 플랫폼 + Argo CD 설치 + 시작용 프로젝트·루트 Application 1개, Argo CD = 앱·ScaledObject·앱 Ingress. "한 앱은 한쪽만 관리"(07 원칙) 유지. 같이 정할 것: UI 노출(내부 ALB/Istio), 로그인(GitLab OIDC 또는 고객 SSO, admin은 비상용), HA 여부(mgmt 용량, 고칠 것 3과 연결)
    - 근거: AWS 문서 argocd-considerations / argocd-private-access / argocd-comparison, AWS 블로그 "Accessing private Git repositories from Amazon EKS Capability for Argo CD"
- **2026-12-14 6차 (5차 인수인계 수행: 고칠 것 1~4 실계정 재확인 완료, 새 문제 2건 수정, 전체 destroy)** — 06 README 12장 "재확인", 07 README 5장
  - 배포: 00 → 01 → 02-shared → 04 → 05 (mgmt t3.large **3**, 서버 05 test.tfvars는 destroy 뒤 원래대로) → 06 p3 → p5 → 07 → 06 지우고 새로 설치 → 전체 destroy. 02-s3 생략. 서버 스크립트 `~/deploy-1214.sh`, `~/import-1214.sh`(Istio 차트는 GitHub 묶음 + `helm package`, root 확인용 `app/demo/root:1.29`), `~/fresh-1214.sh`, `~/destroy-1214.sh`. `~/tunnel.sh`는 endpoint를 클러스터에서 읽게 고침(옛것 `tunnel.sh.0614`), 07 `test-p6.tfvars`(root 앱) 추가 (모두 커밋 안 함)
  - **재확인 결과**: ① apply 후 plan 변경 0 (새로 설치 후에도) ② LBC 업그레이드 뒤 인증서·caBundle 유지 ③ KEDA sqs 나중에 켜면 operator 자동 재시작, SQS 2→4 ④ 07 root 이미지 거부, 정상 앱 200 → **모두 통과**. `atomic`은 되돌리기 자체가 실패하면 릴리스가 남음(Kyverno) → `helm uninstall --no-hooks`
  - **새 문제 (수정함, 06 mock 33개 통과, 실계정 새로 설치로 확인)**: 06을 한 번에 설치하면 (지난번은 단계별이라 안 드러남)
    6. LBC webhook(mservice, Fail)이 LBC 준비 전 Service 생성을 막음 → Karpenter·KEDA 실패, gateway 시간 초과. 수정: eks-platform `local.after_lbc`를 CA·Karpenter·istiod·Kyverno·KEDA Pod 주석 `iac/lb-controller`에 (값 참조 순서)
    7. Kyverno 설치 전 훅 Job이 `global` 배치만 봄 → taint 노드뿐이면 실패. 수정: Kyverno `global.nodeSelector·tolerations`
  - 다음: 고칠 것 3(mgmt 노드 크기 안내)·5(작은 것) → GitLab에서 06 실행 준비·검증 → ⑤ External Secrets, Prometheus·Grafana. IRSA는 필요 없음(KEDA Pod Identity 동작, 4차)
- **2026-12-14 5차 (인수인계: 고칠 것 1~4 실계정 재확인은 다른 환경에서, 사용자 요청)** — 수정 커밋 `eda2ee4` (push함)
  - 시작: 세 repo `git pull` (브랜치 `tf1.17-aws6_mgkim`). test-iac 서버를 켜고(꺼져 있으면 사용자에게 요청) 서버 `~/iac/` 두 repo도 pull. **서버에서는 push 안 함**
  - 예상 약 2시간~2시간 30분: 00 → 01 → 02-shared → 04 → 05 apply 40~50분 (02-s3는 이번 확인과 무관해 생략), 06 한 번에 15분, 확인 20~30분, 전체 destroy 30~40분
  - 준비 (지난 검증과 같음, 06 README 0장·12장)
    - 06·07은 test-iac에서 실행, EKS 비공개 endpoint는 `~/tunnel.sh up` (SSM 포트 포워딩 eksadm 경유, 로컬 443 + `/etc/hosts` `# iac-tunnel` 줄), 끝나면 `~/tunnel.sh down`. kubectl은 `~/k.sh`
    - `01-network/test.tfvars`에 autoscaling·sqs endpoint가 들어 있는지 확인 (원본 `test.tfvars.pre-0614`)
    - **mgmt 노드 desired 3으로 미리** (06 전부 켜면 t3.medium 2대 CPU 부족 — 고칠 것 5)
    - 06 tfvars: `test-p3.tfvars`(Istio·Kyverno·KEDA, aws_scalers 없음) → 확인 ②에서 `test-p5.tfvars`(keda aws_scalers ["sqs"]). 07은 `test-p4.tfvars`
    - Istio·KEDA 차트·이미지가 ECR `iactest/`에 있어야 함 (지난번 destroy 때 26개 삭제함 → 다시 반입, 06 README 4·9장. Istio 차트는 GitHub 릴리스 묶음에서 `helm package`)
  - 확인 목록
    1. 06 apply 직후 다시 plan → **변경 0** (helm 릴리스 업그레이드 없음, `helm history` revision 그대로)
    2. LBC 업그레이드 뒤에도 webhook 인증서 유지 (`keepTLSSecret`), 06 apply 실패 시 릴리스가 남지 않음 (`atomic`)
    3. p3 → p5로 KEDA aws_scalers 켜기 → keda-operator Pod가 **자동 재시작**, SQS ScaledObject 확장 (`~/keda.sh`, 지난번 2→4)
    4. 07: root로 도는 이미지가 거부되는지(컨테이너 `runAsNonRoot`), 정상 앱(`app/demo/web:1.29`, 8080) 200
  - 결과는 06 README 12장 "발견한 문제"·07 README 5장·이 파일에 기록 → 전체 destroy (`~/destroy-0614.sh`, 07부터 역순), ECR `iactest/` 정리, 남은 리소스 확인 (`~/left.sh`), test-iac 중지
  - 삭제 금지: IAM 정책 `NdsManagingPolicy`·`NdsOperatingPolicy`·`sts`, test-iac 인스턴스·EIP·기본 VPC·역할 `role-terraform-iac`
  - 그 다음: 고칠 것 5·6 → GitLab에서 06 실행 준비·검증 → ⑤ External Secrets, Prometheus·Grafana
- **2026-12-14 4차 (06·07 실계정 검증 완료 · 전체 destroy 완료, 코드 수정 전)** — 결과 06 README 12장, 07 README 5장 끝
  - 테스트 계정(폐쇄망) 00 → 01 → 02-shared → 02-s3 → 04 → 05 → 06 ①(기반+CA) → ②(Karpenter) → ③(Istio·Kyverno·KEDA) → KEDA sqs → 07 앱 → 전체 destroy. **모두 동작 확인** (CA 확장, Karpenter 추가·consolidation, ALB·NLB 생성·삭제, sidecar·Ingress 200, Kyverno 정책 Ready, KEDA SQS 2→4)
  - **QA 1번 실계정 통과**: 키 ID 없는 `aws:kms`·`aws/s3`·AES256 거부, 헤더 없음·지정 CMK 허용 (AWS 서비스 업로드는 미확인)
  - **KEDA는 Pod Identity로 동작 → IRSA 필요 없음** (IRSA 방침 결정 근거)
  - **eksadm에서 06 apply 불가** (폐쇄망에 IAM endpoint 없음 → 06이 만드는 IAM 역할 실패). 이번엔 test-iac에서 SSM 포트 포워딩(eksadm 경유)으로 EKS 비공개 endpoint에 붙어 실행 → **사용자 결정: 한 환경 배포는 작업자 PC, GitLab 환경 구성 후에는 GitLab Runner(cicd 03-runner)에서 실행** (06 README 0장). PC: AWS API는 인터넷, EKS는 고객 VPN·DNS 또는 SSM 포트 포워딩(eksadm 경유, 이번 검증 방식). Runner: IAM은 egress.proxy·NAT, 남은 준비물 = Resolver inbound DNS, TGW 경로, cluster SG 443 Runner 대역, Runner 역할 관리자 등록, job 이미지 AWS CLI·kubernetes·helm mirror. eksadm은 확인용
  - **고칠 것** — 1~4 **수정함** (사용자 "말한대로 진행", mock 테스트 06 33개·07 16개 통과, fmt 통과, **실계정 재확인 전**)
    1. ~~OCI 차트 Helm 릴리스가 apply마다 업그레이드~~ → ECR 토큰을 helm provider `registries`로 (`06-eks-pod/platform.tf` `local.chart_registries`, `versions.tf`), `helm_release` `repository_username·password`·eks-platform 입력 `chart_auth` 제거
    2. ~~LBC webhook 인증서 교체로 istiod 실패 + 실패 릴리스 남음~~ → LBC `keepTLSSecret = true` (차트 기본 false) + eks-platform 모든 `helm_release`(12개) `atomic = true`
    3. ~~07 컨테이너 `runAsNonRoot` false~~ → 컨테이너 `security_context`에도 `run_as_non_root`, eks-app 출력 `settings.run_as_non_root`(실제 Deployment 값)로 테스트
    4. ~~KEDA aws_scalers 나중에 켜면 operator 재시작 필요~~ → operator Pod 주석 `iac/pod-identity-association` = 연결 ID
    5. (남음) mgmt 노드 크기 안내 (06 전부 켜면 t3.medium 2대 부족, Karpenter 방식은 mgmt 자동 확장 없음)
    6. 작은 것: istiod·gateway 노드 분산, Karpenter 노드 Name 태그, 06 계약 svc tolerations에 사이트 taint, Kyverno 제외 목록(fluent-bit·kube-state-metrics)
  - Istio 차트 반입 방법 변경 (googleapis helm 저장소 403 → GitHub 릴리스 묶음에서 `helm package`), 06 README 9장 반영
  - 정리: 07:5, 06:44, 05:50, 04:70, 02-s3:9, 02-shared:36, 01:61, 00:46 destroy, ECR `iactest/` 26개 삭제, 남은 리소스 0 확인 (EventBridge 3개는 AWS 관리형). 서버 스크립트 `~/destroy-0614.sh`, `~/tunnel.sh`(up|down|check), `~/k.sh`, 서버 tfvars `06-eks-pod/test-p1·p2·p3·p5.tfvars`, `07-eks-app/test-p4.tfvars` (커밋 안 함). `01-network/test.tfvars`는 autoscaling·sqs endpoint 추가 상태 (원본 `test.tfvars.pre-0614`)
  - **다음**: 1~4 수정의 실계정 재확인 (apply 두 번째 plan이 변경 0인지, KEDA 나중에 켜기, root 이미지 거부) — 다음 실계정 검증 때 같이 → "고칠 것" 5·6 → GitLab에서 06 실행 준비·검증 (cicd repo와 같이: Runner job 이미지 provider mirror, EKS 접속 경로) → ⑤ 남은 선택형 (External Secrets, Prometheus·Grafana)
- **2026-12-14 3차 (provider 잠금 파일 커밋, 사용자 결정 "권장대로")**
  - `.gitignore`: 단계 폴더·`tests/`의 `.terraform.lock.hcl`만 커밋 (`deployment/` 등은 계속 무시, `tests/.gitignore`도). 잠금 파일은 linux_amd64(CI)·windows_amd64(PC) 해시, `terraform providers lock -fs-mirror`로 만듦
  - 버전: aws 6.74.0, kubernetes 3.6.0, helm 3.3.0, dns 3.4.3, **archive 2.8.1**(module repo 모듈이 버전 없이 쓰던 것 → 잠금 파일로 고정)
  - `ci/pipeline.sh`: 모든 `terraform init`에 `-lockfile=readonly` (잠금 파일과 다르거나 없으면 멈춤). `ci/prepare_tools.sh`: mirror에 `tests/`도 포함 (tests는 versions.tf 없이 main.tf에 required_providers)
  - provider 버전을 올릴 때: 잠금 파일 갱신·커밋 → prepare_tools download·upload (ci/README)
  - 확인: 각 폴더 `init -backend=false -lockfile=readonly -plugin-dir=<mirror>` + validate. push `092281a` (QA 수정 `8f80cb6`, cicd fmt `49e494f`)
  - 하위 `.gitignore`가 잠금 파일을 따로 무시하던 00-bootstrap·01-network·03-compute·tests도 `!/.terraform.lock.hcl` 추가
  - 주의: 맥·ARM 리눅스에서 쓰려면 잠금 파일에 그 플랫폼 해시 추가 (`terraform providers lock -platform=...`)
  - legacy 지적(fmt·옛 규칙·`terraform.auto.tfvars` 값)은 사용자가 QA에 검사 예외로 전달 → 그대로 둠
  - **다음 (추천 순서)**
    1. 06·07 실계정 검증: 먼저 eksadm terraform 설치 방식("2번") 결정 (eksadm은 linux_amd64라 잠금 파일 그대로 됨). 확인 목록은 06 README 8~11장, 07 README 5장, QA 1번(AWS 서비스 S3 업로드가 키 ID 없는 `aws:kms`로 막히는지)
    2. IRSA 방침 결정: 1번에서 KEDA가 Pod Identity로 AWS 지표를 읽는지 보고 정함
    3. ⑤ 남은 선택형: External Secrets, Prometheus·Grafana
    4. 기타 실계정 확인: cicd HANDOFF 8장 egress, Backup 새 타입 이름, internal → private NAT 경로(TGW 필요)
- **2026-12-14 2차 (QA 지적 수정, 사용자 승인 "진행해줘")** — 외부 QA 판정 "조건부 보류"의 3건 + fmt
  1. [높음] `deployment/s3-core/policy.tf`: 거부 문 `DenyKmsWithoutKeyId` 추가 (암호화 헤더 있음 + 키 ID 헤더 없음 → 거부). `aws:kms`만 주고 키 ID를 빼면 S3가 버킷 기본 키가 아니라 AWS 관리형 `aws/s3`를 써서 지정 CMK 강제가 우회되던 문제. 헤더 없는 업로드는 그대로 허용(기본 암호화 = CMK). 02-s3 테스트 14개 통과 (sid 목록 + 조건 검사 추가), 02-s3 README 보안 기본값
     - ⚠️ 실계정 확인: AWS 서비스 업로드(로그 전달 등)가 `aws:kms`만 주고 키 ID를 빼는지 → 그런 버킷에서 거부되는지
  2. [중간] `ci/pipeline.sh`: MR 대상에 사이트 설정 변경 반영 (`changed_sites`). `config/<사이트>/policy.json`·`site.env`가 바뀌면 그 사이트 모든 단계, `config/example/policy.json`이 바뀌면 자기 policy.json 없는 사이트 모두. 임시 git 저장소 시뮬레이션 5가지 확인 (사이트 policy만·site.env만·example만·단계 코드만(기존 동작)·문서만(대상 없음))
  3. [중간] CI 도구 sha256: `ci/versions.env`에 공식 배포처 sha256 채움 (terraform 1.17.2 linux_amd64.zip, conftest 0.71.1 Linux_x86_64.tar.gz, trivy 0.77.0 Linux-64bit.tar.gz), `s3_get`은 비어 있으면 **멈춤** (처음 준비할 때만 CI 변수 `ALLOW_UNVERIFIED_TOOLS=true`). 가짜 aws로 4가지 시뮬레이션 (맞음·틀림·빈 값·빈 값+허용). ci/README
  4. fmt: cicd `03-runner/tests/stage.tftest.hcl` 들여쓰기(`b396fb3`에서 생김), `legacy/README.md`에 재사용 금지 경고 (legacy fmt는 고치지 않음, CI 검사 대상 아님). module repo는 통과
  - **결정 대기 (QA 범위 밖 발견)**
    - ~~provider 잠금 파일 커밋~~ → 위 "2026-12-14 3차"에서 처리
    - **공개 repo** `legacy/terraform.auto.tfvars`에 실제 값으로 보이는 계정 ID(`root_account`), TGW·Resolver 규칙 ID, IP 대역, Keycloak 항목이 커밋돼 있음 → 현재 파일에서 지울지, git 이력까지 지울지(이력 재작성·강제 push 필요)
- **2026-12-14 (IRSA 현황 확인, 코드 변경 없음)**
  - OIDC provider는 04-eks가 만들고 계약에 `oidc_provider_arn`·`oidc_provider`를 올림. 06·07은 전달만 하고 쓰는 곳 없음
  - IRSA 역할 경로는 없음: `deployment/eks-pod-roles` 역할은 전부 Pod Identity 전용 (신뢰 `pods.eks.amazonaws.com`)
  - 방침(추천): 실계정에서 KEDA가 Pod Identity 자격 증명으로 SQS 등을 읽는지 먼저 확인 → 안 되면 그때 eks-pod-roles에 역할별 신뢰 선택(Pod Identity / IRSA: OIDC + `system:serviceaccount:<ns>:<sa>` 조건) 추가. 사용자 최종 결정은 아직
  - 다음: ⑤ 나머지 (External Secrets, Prometheus·Grafana) 또는 06·07 실계정 검증
- **2026-12-13 (⑤-3 06 KEDA 구현, mock 테스트만, 실계정 검증 전, push `14c74a2`)** — 06 README 11장
  - 사용자 결정: keda-operator Pod Identity 역할에 읽기 권한, 기본 `aws_scalers = []`(역할·endpoint 요구 없음, 이유는 README 11장), ScaledObject는 CI/CD 매니페스트
  - 06 입력 `keda` { enabled, chart_version 2.21.1, image_tag 2.21.1, replicas {operator 2, metrics_server 1, webhooks 1}, aws_scalers (sqs, cloudwatch, dynamodb, kinesis) }
  - `deployment/eks-platform/keda.tf`: Helm keda (namespace keda, mgmt, 이미지 `<reg>/ghcr/kedacore/…`), aws_scalers가 있으면 Pod Identity 연결 (Helm은 연결 출력 cluster_name 참조로 뒤에)
  - `deployment/eks-pod-roles`: 템플릿 `keda` (`keda.tf`에서 고른 지표만 정책 문, 이 계정·리전), 새 입력 `keda_scalers`, 새 출력 `inline_policies`(확인·테스트용)
  - 폐쇄망 endpoint 검사: sqs → sqs, cloudwatch → monitoring, kinesis → kinesis-streams, dynamodb → gateway dynamodb
  - 테스트: 06 33개(새 5), 04-eks 17·05-eks-node 24·07 16 회귀 통과
  - 다음: ⑤ 나머지 (External Secrets, Prometheus·Grafana) 또는 06·07 실계정 검증
- **2026-12-13 (⑤-2 06 Kyverno 구현, mock 테스트만, 실계정 검증 전, push `5c2f02b`)** — 06 README 10장
  - 사용자 결정: Kyverno 1.20.0(차트 3.10.0) + **ValidatingPolicy**(CEL) — 1.20부터 ClusterPolicy는 실행 안 됨(사용자가 처음 ClusterPolicy를 골랐다가 이 사실 확인 후 변경). 이미지 경로 새 접두어 **`ghcr/`** (cicd 02-registry 문서에도 추가), repo 안 정책 3개 각각 선택, 기본 **Audit** + 사이트 Enforce
  - 06 입력 `kyverno` { enabled, chart_version, image_tag, replicas {admission 3, background 2, cleanup 2, reports 2}, action, policies, allowed_registries, exclude_namespaces }
  - `deployment/eks-platform/kyverno.tf`: Helm kyverno(namespace kyverno, global.image.registry = `<reg>/ghcr`, mgmt 배치, webhook 정리 훅) → repo 차트 `charts/iac-policies` (restrict-registries, disallow-latest-tag, require-resources). Audit = [Audit]+Ignore, Enforce = [Deny]+Fail. 시스템·addon namespace 기본 제외
  - 이미지 7개 `ghcr/kyverno/{kyverno,kyvernopre,background-controller,cleanup-controller,reports-controller,kyverno-cli,readiness-checker}:v1.20.0` (ghcr.io에 있음 확인), 차트 `charts/kyverno:3.10.0`
  - 테스트: 06 28개(새 3) 통과. **정책 차트 렌더링은 로컬 helm 없어 미검증** → 실계정 확인 목록
  - 다음: ⑤ 나머지 (KEDA, External Secrets, Prometheus·Grafana) 또는 06·07 실계정 검증
- **2026-12-13 (⑤-1 06 Istio 구현, mock 테스트만, 실계정 검증 전, push `ce4f47e`)** — 06 README 9장
  - 사용자 결정: sidecar + istio-cni (Pod Security baseline 통과), gateway 앞단 **NLB**(LB Controller, Pod IP, 기본 internal. ALB는 WAF 필요 시 나중에 선택형), 07은 06 계약 따라 자동, mTLS 기본 PERMISSIVE + `strict_mtls` 선택
  - 06 입력 `istio` { enabled, version 1.32.1, istiod_replicas 2, strict_mtls, inject_app_namespaces, ingress_class istio, gateway { enabled, scheme, replicas 2, max_replicas 5 } }
  - `deployment/eks-platform/istio.tf`: Helm base → cni → istiod(mgmt) → gateway(svc, NLB `<np>-nlb-istio-01`), IngressClass `istio`, STRICT용 repo 차트 `charts/istio-mesh`. 순서는 앞 릴리스 namespace 값 참조, gateway Service 주석에 LB Controller 릴리스 이름 참조(지울 때 NLB 먼저) — depends_on 없음
  - 이미지 `docker-hub/istio/{pilot,proxyv2,install-cni}`, 차트 `charts/{base,cni,istiod,gateway}`. HPA는 05 addon metrics-server 있을 때만
  - plan 막음: gateway인데 lb_controller 꺼짐, 폐쇄망 internet-facing, pod_security에 istio-system, NLB 이름 32자 초과
  - 계약 platform: gateway가 있으면 `ingress_class = "istio"`, `istio { version, inject_label, strict_mtls, gateway }` → 07: namespace에 `istio-injection=enabled`, Ingress ALB 주석 생략(`deployment/eks-app` 입력 `ingress_alb`), scheme이 gateway와 다르면 막음
  - 테스트: 06 25개(새 4), 07 16개(새 2) 통과
  - 다음: ⑤ 나머지 (Kyverno, KEDA, External Secrets, Prometheus·Grafana) 또는 06·07 실계정 검증
- **2026-12-11 (④ 07-eks-app 앱 보조 배포 구현, mock 테스트만, 실계정 검증 전, push `df77021`)**
  - **사용자 결정**: 07은 **보조 배포**(이미 만들어진 이미지를 바로 올림). 앱 배포의 기본은 CI/CD → 범위 축소: CSV·HPA·PVC·Pod Identity·Secret 참조·namespace 한도·공용 Helm 차트 **안 함**. 이미지 확인은 **A안**(06 코드를 공용으로 빼서 같이 씀)
  - 새 공용 조합 `deployment/ecr-image-check` (조회만: 같은 계정·리전 ECR이면 `aws_ecr_repositories`+`aws_ecr_images`로 태그 확인, 출력 is_ecr·same_ecr·account·prefix·repos·missing). **06 `platform.tf`도 이것을 씀** (06 테스트 override 대상만 `module.image_check[0].data...`로 바꿈, 21개 그대로 통과)
  - 07 `apps.tf` + 새 조합 `deployment/eks-app` (kubernetes 리소스: namespace, Deployment, Service, Ingress, PDB)
    - 입력 `apps` (tfvars만): namespace, image(`app/<서비스>/<이름>:<태그>`, latest 거부), replicas(2), cpu·memory requests(필수), cpu_limit(없음)·memory_limit(=memory), port, ingress{host, path "/", scheme internal}, env, run_as_root(false). `image_registry`(null이면 06 계약)
    - 06 계약은 `aws_ssm_parameters_by_path`로 읽음 (06에서 아무것도 안 켜서 계약이 없어도 오류 아님)
    - 자동: svc 배치, 06 Pod Security 라벨을 07 namespace에, 컨테이너 보안 기본(runAsNonRoot, seccomp RuntimeDefault, 권한 상승 금지, capabilities drop ALL), PDB(replicas ≥ 2, maxUnavailable 1), Ingress annotation scheme·target-type ip
    - plan 막음: 레지스트리 없음, ECR에 이미지 없음, ingress인데 06 IngressClass 없음, 폐쇄망 internet-facing, restricted인데 run_as_root. 다른 레지스트리는 check 경고
  - 테스트: 07 14개 통과 (새 8), 06 21개 회귀 통과
  - 문서: 07 README 전면 갱신(3장 입력, 넣지 않은 것, 5장 실계정 확인), 06 README 8장 코드 줄, 루트 README 07 줄, tfvars 예시
  - 다음: ⑤ 06 나머지 선택형 (Istio, Kyverno, KEDA, External Secrets, Prometheus·Grafana) 또는 06·07 실계정 검증
- **2026-12-10 (06·07 README 설계 반영, 코드 변경 없음)** — 진행 순서 ①
  - `06-eks-pod/README.md`: 3장 구성요소 전부 선택형(기본 꺼짐) 표 + Pod Identity, 노드 확장 CA/Karpenter 택1(Karpenter는 svc만), 4장 이미지·차트 반입(경로 규칙 = cicd 02-registry `ecr-public/`·`k8s/`·`quay/`·`docker-hub/`·`app/<서비스>/`, 입력 `image_registry`, 필요 이미지 목록·없는 이미지 plan 막기), 5장 정할 것, 6장 구현 순서
  - `07-eks-app/README.md`: 이미지 앱만(소스 빌드 앱은 CI/CD, 한 앱은 한쪽만), 3장 앱 입력(`src/apps.csv`/tfvars) 항목과 만드는 것
  - 루트 README 단계 표 06·07 줄
  - 멀티 계정(중앙 ECR 교차 계정 pull)은 Control Tower 단계에서 (cicd repo 2026-12-10 결정) → 지금은 같은 계정 ECR 기준
  - **사용자 결정 (권장대로)**: Helm 차트 ECR OCI `charts/<차트>` 기본 + `.tgz` 선택(`chart_source`), Karpenter는 svc 노드만, `image_registry` 입력 하나, 07 namespace 한도는 선택 입력
- **2026-12-10 2차 (② 06 기반 구현, mock 테스트만, 실계정 검증 전)**
  - 06-eks-pod `platform.tf` + 새 조합 `deployment/eks-platform` + `eks-pod-roles` 템플릿 `pod-lbc.json.tftpl`(LB Controller 공식 정책 v3.7.1, `arn:${partition}`)
  - 입력 (전부 기본 꺼짐): `image_registry`, `chart_source`(oci|local), `storage_classes.gp3`(ebs 키, 기본 표시)·`.efs`(02-efs 키), `lb_controller`(차트 3.7.1, 이미지 v3.7.1, 2개, IngressClass `alb`), `priority_classes`(iac-platform 1000000·iac-service-high 100000), `pod_security`(baseline/restricted, 시스템 namespace 거부)
  - 읽는 계약 추가: 01-network base(vpc_id, name_prefix), 00-bootstrap kms(gp3), 02-efs(efs). 05 계약 `addons`로 ebs·efs csi 확인
  - 이미지 검사: 경로 규칙 고정, 같은 계정·리전 ECR이면 `aws_ecr_repositories`+`aws_ecr_images`로 이미지·oci 차트 태그 확인 → 없으면 output `platform` precondition으로 막음(아무것도 안 만듦). 다른 레지스트리는 check 경고. 출력 `images`(반입 목록)
  - ECR oci 차트 인증: `aws_ecr_authorization_token` → eks-platform `chart_auth`(sensitive 변수, 출력에 안 섞이게)
  - 계약 `/iac/<site>/06-eks-pod/platform` (07이 읽음)
  - 테스트 13개 통과 (기존 6 + 새 7). eks-platform 출력 `settings`로 Helm 값·StorageClass 값 검사 (테스트가 모듈 안 리소스를 직접 못 봄)
  - 문서: 06 README 3·5·6장 갱신, 8장 "구현한 기반 구성요소"(반입 명령, 실계정 확인 목록: ELB 서브넷 태그, acm endpoint, 옛 gp2 기본, oci 인증)
  - push `a52ef00`
- **2026-12-10 3차 (③ 노드 확장: Cluster Autoscaler, mock 테스트만, 실계정 검증 전)**
  - **사용자 확인**: CA·Karpenter는 사이트마다 **하나만**(`node_autoscaler` = null | "cluster-autoscaler" | "karpenter"). 구현 순서는 CA 먼저, Karpenter 다음 작업
  - 06 `node_autoscaler`, `cluster_autoscaler`(차트 9.61.0, 이미지 v1.37.0, replicas 1). 이미지 `k8s/autoscaling/cluster-autoscaler`, 차트 `charts/cluster-autoscaler`
  - Pod Identity 역할 `<np>-role-podca-01`: eks-pod-roles 템플릿 `pod-ca.json.tftpl` (조회 + `aws:ResourceTag/k8s.io/cluster-autoscaler/<클러스터> = owned` ASG만 SetDesiredCapacity·Terminate). 템플릿 변수 `cluster_name` 추가
  - Helm 값: autoDiscovery clusterName, awsRegion, SA `cluster-autoscaler`, mgmt 배치, `iac-platform` 우선순위, expander least-waste, balance-similar-node-groups
  - plan 막음: 폐쇄망인데 01-network endpoint `autoscaling` 없음(01-network endpoints 계약 읽음), 이미지 minor ≠ 클러스터 minor, `karpenter`(아직 구현 전)
  - **module repo**: `aws-eks-workload/node-group` `lifecycle.ignore_changes = [scaling_config[0].desired_size]` → 05 apply가 Autoscaler가 바꾼 노드 수를 되돌리지 않음. desired는 처음 만들 때만, min·max는 반영
  - 테스트: 06 17개 (새 4), 05-eks-node 24개, 04-eks 17개 통과
  - 다음: Karpenter (svc 노드만, 노드 정의는 repo 안 Helm 차트, 노드 역할·인스턴스 프로필은 Terraform이 미리, SQS·EventBridge, endpoint sqs·ssm) → ④ 07 이미지 앱 → ⑤ 나머지 선택형
- **2026-12-10 4차 (③ 노드 확장: Karpenter, mock 테스트만, 실계정 검증 전)**
  - 06 `node_autoscaler = "karpenter"` + `karpenter` 입력 (이미지·차트 1.15.4, replicas 2, slot 기본 svc1, ami_id/ami_alias, disk_size, metadata_hop_limit, labels, taints, requirements, limits, expire_after, consolidation). 이미지 `ecr-public/karpenter/controller`, 차트 `charts/karpenter`
  - eks-platform `karpenter.tf`: 노드 역할 `<np>-role-kpnode-01`(05 노드그룹과 같은 정책 + logs-guard) + 인스턴스 프로필 `<np>-ipf-kpnode-01` + access entry EC2_LINUX, SQS `<np>-sqs-karpenter-01` + 큐 정책 + EventBridge 규칙 5개(`<np>-evb-rule-kp*-01`, target `pass_event`), Pod Identity, Helm `karpenter`(mgmt 배치, isolatedVPC = 폐쇄망, digest 비움, clusterEndpoint) → Helm `karpenter-nodes`(repo 안 차트 `deployment/eks-platform/charts/karpenter-nodes`, EC2NodeClass·NodePool `svc`, 값은 Terraform이 만듦)
  - eks-pod-roles 템플릿 `pod-karpenter.json.tftpl` (공식 v1.15.4, 인스턴스 프로필 생성·삭제 권한 뺌), 템플릿 변수 `region`·`account_id`·`karpenter_node_role_arn`·`karpenter_queue_arn` 추가 (data aws_region·aws_caller_identity 추가)
  - 노드 값: 서브넷 = 04 `slot_subnet_ids[slot]`, SG = 클러스터 SG + 같은 칸 05 노드그룹 SG, AMI = ami_id → ami_alias → 같은 칸 노드그룹 custom AMI → release_version 날짜 `al2023@v<날짜>`, 라벨 `iac/role = svc`, 루트 디스크 ebs 키
  - plan 막음: 폐쇄망 endpoint `sqs`·`ssm` 없음, 칸 서브넷 없음, AMI 못 정함, ebs 키 없음, 관리 노드 분리 안 됨. `ami_alias` latest 거부
  - module repo: SQS 모듈 2개, event-target `pass_event`. NAMING.md `sqs`·kpnode, 06 README 8장 "Karpenter"·실계정 확인 목록, tfvars 예시. 06 README 8장 표의 CA 중복 줄 정리
  - 테스트: 06 21개 통과 (새 5, "karpenter_not_yet" 제거), 회귀 05-eks-node 24개·04-eks 17개 통과 (eks-pod-roles 변경)
  - 다음: ④ 07 이미지 앱 → ⑤ 나머지 선택형 (Istio, Kyverno, KEDA, External Secrets, Prometheus·Grafana)
  - **2026-12-10 마감 (다른 환경에서 이어 감)**: module·deploy repo 모두 push함. 새 환경에서는 세 repo(module, deploy, deploy-cicd)를 `git pull` 한 뒤 ④ 07-eks-app 이미지 앱부터 (설계는 `07-eks-app/README.md` 3장, 앱 입력 `src/apps.csv`/tfvars → namespace, Deployment, Service, Ingress, HPA, PDB, Pod Identity). 06 구성요소(LB Controller, CA, Karpenter) 실계정 검증은 아직 (06 README 8장 "실계정에서 확인할 것", eksadm terraform 설치 "2번" 결정 필요)
- **2026-12-09 (Runner 외부 출구)** IAM·Route 53 API 경로 결정: cicd 03-runner tfvars `egress` — 폐쇄망은 고객 프록시(`egress.proxy.url`, 기본), 폐쇄망이 아니면 NAT. 프록시는 Runner가 job 환경 변수로 넣으므로 **이 repo 코드·tfvars 변경 없음** (`ci/README.md` 설명만). 실계정 확인은 cicd HANDOFF 8장
- **2026-12-08 마감 (다른 환경에서 이어 감)** → cicd repo **`HANDOFF.md` 맨 위 "다른 환경에서 이어 갈 때"** 부터. 코드 변경 없음, 테스트 계정 test-iac 중지함. 다음: IAM·Route 53 경로 결정 → 서비스 계정 단계 → 이 repo 06·07
- **2026-12-08 2차 (GitLab 파이프라인 실계정 실행 검증, cicd repo와 같이)**
  - 테스트 GitLab(cicd 02-gitlab) + Runner(cicd 03-runner)에서 이 repo 파이프라인 실행: CI Lint 통과, MR(check → plan → conftest 10개·Trivy 0건), 웹 실행 apply → destroy (사이트 `cicdsvc` 01-network). 결과는 cicd repo `03-runner/README.md` "실계정 검증"
  - **고친 것**: `ci/prepare_tools.sh` provider mirror 전에 `terraform get` (모듈 없으면 "Module not installed"), `ci/pipeline.sh` 대상 계산 반복문 끝 `[ ] && echo` → `if` (`set -e`로 마지막 단계에 tfvars가 없으면 메시지 없이 종료)
  - **폐쇄망 endpoint (DevOps VPC)**: 이 repo 단계 공통 `ec2`, `kms`, `tagging` 필요 (cicd 03-runner README). **IAM·Route 53은 endpoint 없음** → IAM 역할·DNS를 만드는 단계는 폐쇄망 Runner로 못 돌림 (결정 필요, cicd HANDOFF 7장)
  - 같은 계정에 cicd VPC와 사이트 VPC를 두면 VPC 이름이 같아져 vpce `skip_if_exists`(VpcName 태그)가 상대 endpoint를 집음 (단일 계정 시험에서만). 계정을 나누면 없음
  - push: 이 repo `5622c5b`, cicd `5fd3910`
- **2026-12-08 (인수인계)** 실계정 검증(03-runner, 이 repo 파이프라인)은 다른 환경에서 진행 → cicd repo **`HANDOFF.md`** 를 먼저 읽을 것
- **2026-12-08 (Runner: cicd repo 03-runner 추가, cicd push `98d0972`)**
  - 이 repo 파이프라인(태그 `terraform`)을 돌릴 Runner는 cicd repo `03-runner`가 만듦: 서버 2대, docker executor, job 이미지 = DevOps ECR `tools/terraform-runner` (`TF_CI_IMAGE`), GitLab 사설 CA 자동 신뢰, 토큰은 담당자가 Secrets Manager에 넣음, 서비스 계정은 실행 역할 assume role (기본 이름 `*-role-terraform-01`, 서비스 계정 단계에서 확정)
  - 이 repo 변경: `ci/README.md` Runner 줄만. 다음: 실계정에서 Runner 등록 → 이 파이프라인 실행 검증
- **2026-12-08 (GitLab 파이프라인 추가, GitLab 실행 검증 전)**
  - 참고: 사용자가 준 `Downloads/hnb_iac_code/ibj-workload-deploy/.gitlab-ci.yml` (plan → tfsec·conftest → 수동 apply → destroy, 도구·provider를 S3에서 받음, MR 라벨로 환경 선택)
  - **사용자 결정**: 파일은 **이 repo에 직접**, 대상은 **MR = 바뀐 단계 자동 / 웹 실행 = SITE·STAGE·ACTION 드롭다운**, 검사는 **fmt·validate·테스트 + conftest + Trivy**, 도구는 **참고처럼 S3(도구 버킷)에서 받기**
  - 파일: `.gitlab-ci.yml`(check → plan → policy·security → apply), `ci/pipeline.sh`(check|plan|policy|security|apply), `ci/prepare_tools.sh`(인터넷 PC에서 terraform·provider mirror·conftest·trivy 받고 공식 sha256 확인 → 도구 버킷 업로드), `ci/versions.env`(terraform 1.17.2, conftest 0.71.1, trivy 0.77.0, sha256은 업로드 후 채움), `policies/closed_network.rego`(+ 테스트 13개, `conftest verify` 통과), `config/example/`(site.env, policy.json), `config/README.md`, `ci/README.md`, `.trivyignore`
  - 동작: 단계 폴더 `terraform.tfvars`(예시)는 지우고 `config/<사이트>/<단계>.tfvars`만 씀, backend는 site.env 값으로 `-backend-config`, 대상 계정은 `TF_ROLE_ARN` assume, apply는 plan 파일 그대로(웹·기본 브랜치·수동, `resource_group`), module repo는 `CI_JOB_TOKEN`으로 clone(개인 토큰 안 씀), provider는 filesystem mirror만
  - 확인한 것: 스크립트 문법, 대상 계산 시뮬레이션(웹·MR·공용 코드 변경·문서만 변경), conftest 정책·`--data` 사이트 값. **안 한 것**: GitLab CI Lint(YAML), 실제 Runner 실행 (03-runner·서비스 계정 실행 역할이 아직 없음)
  - 다음: cicd repo 03-runner(Runner EC2, job 이미지 `TF_CI_IMAGE`, 도구 버킷 읽기·실행 역할 assume 권한) → 서비스 계정 실행 역할 → 실제 파이프라인 실행 검증
- **2026-12-07 (인수인계: CI/CD repo 새로 시작, 이 repo 코드 변경 없음)**
  - DevOps 계정용 CI/CD Terraform repo를 **GitLab**에 새로 만듦 (GitHub 용량 때문): `https://gitlab.com/darknight1998-group/aws-iac-terraform-deploy-cicd.git`, 브랜치 `tf1.17-aws6_mgkim`. 진행 중인 일·결정은 **그 repo의 CLAUDE.md "작업 현황"**에 있음
  - **이 PC에 그 repo가 없으면 먼저 준비**: 사용자는 원격으로 짧게만 지시함 ("인수인계대로 진행" 등) → Claude가 아래 1~4를 묻지 않고 직접 수행 (막히면 그때만 질문):
    1. 이 repo의 상위 폴더(module·deploy repo가 있는 곳)에서 `git clone -b tf1.17-aws6_mgkim https://gitlab.com/darknight1998-group/aws-iac-terraform-deploy-cicd.git` → 세 repo가 나란히 있어야 함 (상대 경로 `../../aws-iac-terraform-module/...`)
    2. module repo `git pull` (ECR 모듈 `module/container/aws-ecr-workload/*`, 커밋 `e107b37` 이후 필요)
    3. GitLab 인증을 요구하면 사용자에게 Personal Access Token(read_repository·write_repository) 입력을 요청 (토큰을 파일·커밋에 남기지 않음)
    4. 그 repo의 CLAUDE.md를 읽고 "다음: 02-gitlab 구현"부터 이어서 진행 (설계 확정됨, 단계마다 사용자 확인)
  - 06·07 관련: deploy repo의 "이미지 중앙 계정 복제(CI/CD 때)"는 CI/CD repo `02-registry`(DevOps 계정 중앙 ECR, 서비스 계정 교차 계정 pull)로 정해짐
<!-- 작업을 마칠 때마다 갱신. 최신 내용이 위로. -->
- **2026-12-08 (폐쇄망 기본: 상위 존 요구 제거, push `31e048a`)**
  - 사용자 결정: 폐쇄망이 기본. cicd 실계정 검증에서 `root_domain`만 넣어도 계정에 public 상위 존이 있어야 01-network가 만들어지는 문제 발견 → 이 repo도 같이 수정
  - `network-base`: 상위 존은 `enable_public`(public 존 NS 위임)일 때만 찾음. 폐쇄망은 `parent_zone_id = null`
  - `shared-common`: 인증서 검증용 상위 존을 직접 찾음 (`enable_certificate`이고 사이트 public 존이 없을 때만). ACM은 AWS가 public DNS로 검증하므로 폐쇄망이어도 계정에 public 존 `root_domain`이 있으면 발급됨. 없으면 `enable_certificate = false`
  - 테스트: 01-network 8, 02-shared 13, tests/ 77 통과 (mock). 실계정 확인은 아직
- **2026-12-04 (실계정 검증: eksadm 04-eks 이동 · ec2-ops 02-shared · 06/07 접속 골격, 완료 · 정리 완료)**
  - 테스트 계정에 `8da46c4`로 **03-compute 없이** 00 → 01 → 02 → 03-opensearch → 04-eks → 05-eks-node → 06 → 07 apply 성공 (02-shared 36, 04-eks 70, 05-eks-node 51, 06·07 꺼짐 0). repo 코드 수정 없음
  - 02-shared ec2-ops: Lambda 2개 vpce 서브넷 + 공용 SG `sg-ec2ops-01`, 주말 중지 스케줄 DISABLED(`schedule_enabled=false`), 증설 retry 스케줄 ENABLED. `vpce_reserved_ips = 2`(OpenSearch 1 + Lambda 1)로 통과
  - eksadm(04-eks): `Use-eksadm` 서브넷이 없어 **`Use-ec2` 대체 경로**로 생성. 도구 6개 버전 일치, sshd 2222, `/data` 마운트·fstab, docker root `/data/docker`, CloudWatch Agent 동작. 태그 `WEEKEND_STOP_ENABLE`·`EBS_AUTO_GROW`, 루트·sdf 알람 → 증설 Lambda
  - 주말 중지: dry_run 수동 호출 → eksadm 1대만 대상으로 찾음 (중지 안 함)
  - **EBS 자동 증설 실동작**: `/data` 86%로 채움 → 약 2분 뒤 ALARM → 볼륨 10 → 20GB, xfs 확장. 이후 04-eks plan은 마운트 SSM association 1건만 변경 (`VOLUMES` 크기 10 → 20, `grow_actual` 의도대로, 볼륨은 안 건드림)
  - 05-eks-node: 노드 3대(mgmt 2, svc 1), Pod 43개 Running, eksadm kubeconfig로 kubectl 정상
  - 06-eks-pod 켠 상태: terraform·provider를 eksadm에 **임시 복사**해 `eks_pod_enabled=true` plan → 계약 읽기, `aws eks get-token` 접속, `server_version` 조회, placement 정상. eksadm 역할로 state 버킷·Parameter Store 읽기 문제없음 (07은 같은 공용 코드라 생략)
  - ⚠️ eksadm `/tmp`는 tmpfs(작음) → terraform 작업은 `/data`에서. "eksadm terraform 설치(2번)" 정할 때 같이 볼 것
  - 서버 변경 (repo 아님): 시험 tfvars 새 구조로 이동 (원본 `~/tfvars-bak/20261204-ec2ops/`), 06·07 `backend.hcl`·`test.tfvars` 추가, `~/tools-prepare.sh`가 `04-eks/test.tfvars`를 읽게 수정, 새 `~/deploy-ec2ops.sh`, `~/destroy-all.sh`에 07·06 추가
  - 정리 (2026-12-05 완료): `~/destroy-all.sh` 07 → 00 역순 destroy 성공 (07·06: 0, 05: 51, 04: 70, 03-opensearch: 9, 03-compute: 0, 02: 36, 01: 59, 00: 46). AMI·스냅샷·백업 0, VPC·EKS·EC2·Lambda·AOSS·Parameter·볼륨·로그 그룹 0 확인. **test-iac 서버 중지함**
  - **06·07 방향 (사용자 결정, 2026-12-04, 문서·코드 반영 전)**
    - 06-eks-pod: 관리용 구성요소를 **모두 제공하되 전부 선택형**. 후보: AWS LB Controller + ALB IngressClass, Istio(istiod mgmt / gateway svc), 기본 StorageClass(gp3·ebs 키) + EFS StorageClass, PriorityClass·namespace 기본값(Pod Security), Kyverno(규칙 강제), KEDA, External Secrets, Prometheus(AMP)+Grafana. Argo CD는 보류 (CI/CD 설계 때. AWS 관리형 EKS Capability for Argo CD 우선 검토: Identity Center 필수, 시간당 과금, 사설 Git 접근·서울 리전·Terraform 리소스 확인 필요)
    - **노드 확장: Cluster Autoscaler / Karpenter 둘 다 제공, 택1** (기본 없음). 제안: mgmt는 managed 노드그룹 고정, Karpenter는 svc 노드만 (NodePool·EC2NodeClass에 05 칸·라벨·taint·AMI 규칙 반영, SQS·EventBridge·노드 역할·access entry 필요)
    - **07-eks-app: 이미지 앱만** (CI/CD 없이 이미지로 바로 올리는 앱). 입력 `src/apps.csv`/tfvars (이름, namespace, 이미지(태그 필수), replicas, 포트, 리소스, ingress, HPA, PVC, env/Secret 참조) → namespace, Deployment, Service, Ingress, HPA, PDB, Pod Identity. 한 앱은 07 또는 CI/CD 한쪽만 관리
    - **이미지 반입: 지금은 수동.** 제안(확정 전): ECR 경로 규칙을 pull-through cache 경로와 같게 고정(`<접두어>/ecr-public/...`, `k8s/...`, `docker-hub/...`) → 수동(skopeo copy) / pull-through cache(폐쇄망 VPC에서도 동작, 고객 협의) / 중앙 계정 복제(CI/CD 때) 어느 것이든 코드 동일. 06이 필요한 이미지 목록 output + 빠진 이미지는 plan에서 막기. Helm 차트도 ECR OCI 또는 repo .tgz 중 선택
    - **다음 작업 제안 (사용자 확인 대기)**: ① 06·07 README 설계 반영 → ② 06 기반(StorageClass, LB Controller, IngressClass, 이미지 경로 규칙·목록) → ③ 노드 확장(CA·Karpenter) → ④ 07 이미지 앱 → ⑤ 나머지 선택형
- **2026-12-04 (EBS 자동 증설·주말 중지 Lambda를 02-shared로 이동, 실계정 검증 전)**
  - **사용자 결정 (2번안)**: 두 Lambda를 03-compute(ec2-common)에서 **02-shared 새 조합 `deployment/ec2-ops`**로 옮김 → 서비스용 EC2(03-compute)와 eksadm(04-eks)이 같이 씀, 03-compute 없이 EKS만 만드는 사이트에서도 eksadm에 쓸 수 있음. (앞서 "eksadm은 대상 아님"으로 했던 것을 바꿈: 기본 꺼짐, 켜는 것은 선택)
  - 02-shared: 입력 `ebs_auto_grow`(enabled 기본 false, retry_schedule), `ec2_weekend_stop`(03-compute에서 이동, enabled 추가). Lambda는 **01-network VPC endpoint 서브넷**에서 실행 (02에는 EC2 서브넷이 없음), 두 Lambda 공용 SG `<np>-sg-ec2ops-01` → AZ마다 IP 1개 (vpce_reserved_ips에 +1). 01-network `subnets`·`endpoints`, Lambda를 켜면 00-bootstrap kms를 읽음. 계약 `shared.ebs_grow`(enabled, lambda_arn, tag_key, alarm_mark)·`shared.weekend_stop`. output `ec2_ops`가 endpoint·vpce 자리 검사. 테스트 12개 통과
  - 03-compute: `ec2_weekend_stop` 입력 제거, ec2-common은 `ebs_grow`(02-shared 계약)만 받음. auto_grow 볼륨이 있는데 02 Lambda가 꺼져 있으면 output `ebs_grow_check`가 막음, 주말 중지는 check 경고. 테스트 13개 통과
  - 04-eks: eksadm에 `root_auto_grow`, `ebs_volumes[].auto_grow`, `weekend_stop_enable` 다시 추가 (02-shared Lambda 사용, 기본 꺼짐). auto_grow인데 Lambda 꺼짐이면 eksadm을 만들지 않고 output `eksadm`이 막음. 테스트 17개 통과
  - 이름 변경: Lambda SG `<np>-sg-ebsgrow-01`·`<np>-sg-wkstop-01` → 공용 `<np>-sg-ec2ops-01` (Lambda·역할·스케줄 이름은 그대로). 배포된 사이트는 state 이전 필요 (지금은 테스트 계정뿐, 지운 상태)
  - 테스트: `tests/main.tf`·`site.tftest.hcl`도 ec2-ops로 바꿈 (주말 중지 run 2개). `nested_checks.sh` 4개 통과. `tests/` 전체 1차 실행: 32 통과 후 `reject_closed_network_without_cloudwatch_endpoints` 실패 (ec2-common에 aws 직접 사용이 없어져 모듈 루트 테스트에 mock provider가 안 붙음) → `deployment/ec2-common/versions.tf`(required_providers aws) 추가로 해결, 그 run 단독 통과 확인. 재실행 결과 **`tests/` 77개 모두 통과** (2026-12-04 15:02)
  - **남은 일 (다음 순서)**
    1. ~~`tests/` 전체 결과 확인~~ (77개 통과)
    2. 문서: 루트 README 단계 표(02-shared에 EC2 운영 Lambda), "배포 순서"(04-eks·05-eks-node 추가, 03-compute 없이도 EKS 가능), Parameter Store 목록(04-eks/cluster, 05-eks-node/nodes), `03-compute/DESIGN-ec2-app.md`의 옛 "ec2-common 주말 중지", NAMING.md 새 SG(`sg-ec2ops`, `sg-eksadmcommon`)
    3. ~~실계정 테스트~~ (2026-12-04 완료, 위 "실계정 검증" 항목). 당시 준비: 서버 pull, 시험 tfvars 이동 (eksadm·ssh_port 03-compute → 04-eks, 주말 중지 03-compute → 02-shared), 01-network `vpce_reserved_ips`(OpenSearch 1 + Lambda 1 = 2), eksadm 서브넷(`app` use ec2 그대로 또는 `use = ["eksadm"]`), `~/deploy-split.sh`·`~/destroy-all.sh` 순서 확인
    4. 결정 대기: eksadm terraform 설치(2번), 06-eks-pod 내용, 07-eks-app 범위(앱 정의 형식, 이미지 출처)
- **2026-12-04 (eksadm을 04-eks로 이동, 실계정 검증 전)**
  - **사용자 결정**: eksadm은 EKS 전용 (EKS가 없는 프로젝트의 bastion은 따로 만듦). **EC2(03-compute) 없이 EKS만 만들 수 있게** 04-eks가 클러스터와 함께 만듦. EC2 서버는 routable 서브넷을 쓴다고 봄
  - 03-compute: `eksadm` 입력·모듈·출력·도구 버킷 조회·SG 이름표 `eksadm.*`·계약 `ec2.eksadm` 제거 (테스트 14개 통과)
  - 새 `deployment/eksadm-common` (04-eks): 서브넷 = 01-network 태그 `Use-eksadm` → 없으면 `Use-ec2` (routable, 자기 서브넷 안 만듦, 둘 다 없으면 plan 에러), 서버 접근 SG `<np>-sg-eksadmcommon-01`(규칙은 `ec2-common/src/sg_rules.csv`), 접근자 목록·SSH 포트 스크립트. 오류는 `errors` 출력 → 04-eks output `eksadm` precondition
  - 04-eks: `eksadm`(기본 켜짐, `ami`·`project_access` 필수, 데이터 디스크 `ebs_volumes` 예시 `/data` + docker 데이터 `/data/docker`, EBS 자동 증설·주말 중지 없음), `ssh_port` 입력. 03-compute 안 읽음. 클러스터 SG 443·관리자 등록이 같은 state (eks-common은 `var.eksadm != null`로 분기, 관리자 키 `eksadm`. 실행 역할이 eksadm 역할이면 한 번만). eks-common 출력 `sg_base_rules` 추가. 테스트 15개 통과 (새 eksadm 7개)
  - 05-eks-node: eksadm을 04-eks 계약 `cluster.eksadm`에서 읽음 (03-compute 안 읽음). 테스트 24개 통과
  - 01-network(network-base): `purpose_subnets` use에 `eksadm` 허용, 그 서브넷에도 NAT·S3 경로. 01-network 테스트 6개, `nested_checks.sh` 통과
  - ⚠️ 실계정 검증 때: 서버 시험 tfvars에서 eksadm을 `03-compute/test.tfvars` → `04-eks/test.tfvars`로 옮기고(`ssh_port`도), 01-network 시험 서브넷 `app`(use ec2)을 그대로 쓰거나 `use = ["eksadm"]` 서브넷 추가. `~/deploy-split.sh`는 03-compute 없이도 04-eks가 돼야 함
  - **사용자 결정**: eksadm은 내부망 연결이 주 용도 → routable 서브넷만, EKS 대역 안 씀. (자동 증설·주말 중지는 위 항목에서 02-shared Lambda로 선택 가능하게 바뀜)
- **2026-12-04 (06·07 EKS 접속 공용 코드, 실계정 검증 전)**
  - **사용자 결정 (실행 위치)**: 06·07은 같은 코드로 ① eksadm(VPC 안) 또는 ② VPC 밖 실행 서버(DevOps 계정 runner, TGW) 모두 지원. 모드 스위치 없음. **지금은 공용 코드만** 만들고, 테스트는 ①로 함. ②는 문서만 (06-eks-pod README 0장), 필요한 사이트가 생길 때 Resolver inbound endpoint(중앙 네트워크팀 / 01-network 선택 항목) 결정
  - 새 공용 모듈 `deployment/eks-k8s-access` (리소스 없음): 04-eks 계약 → 접속 값(endpoint, CA, `aws eks get-token` exec, 선택 `--role-arn`), 05-eks-node placement → `placement.mgmt`·`placement.svc`, 계약 오류는 `errors` 출력 → 단계 output precondition
  - `06-eks-pod`·`07-eks-app` 골격: kubernetes 3.6.0·helm 3.3.0 provider, 스위치 `eks_pod_enabled`·`eks_app_enabled`(기본 false), `eks_exec_role_arn`, 접속 확인 `data kubernetes_server_version`(출력 `cluster.server_version`), `backend.hcl.example`. 테스트 각 6개 통과 (로컬 Terraform 1.17.2 mock)
  - ⚠️ **실계정 검증 전 필요**: eksadm에 terraform 없음 → 04-eks eksadm 도구 목록에 terraform + provider 미러(aws·kubernetes·helm) 추가 ("2번", 사용자 요청 시). eksadm 역할에 state 버킷·Parameter Store 읽기 권한 확인. 꺼진 상태(enabled=false)에서 빈 host provider가 문제없는지도 실계정 plan으로 확인
  - 실계정 검증 때 test-iac 서버를 사용자가 켬
- **2026-12-04 (07-eks-app 용도 결정)**
  - **사용자 결정**: 07-eks-app은 업무 앱을 **컨테이너 이미지로 만들어 EKS에 올리는 프로젝트**에서 쓰는 선택 단계 (그런 프로젝트가 아니면 배포 안 함). `07-eks-app/README.md`, 루트 README 단계 표에 반영
  - **사용자 결정**: 실제 앱은 CI/CD 파이프라인으로 배포 (Terraform이 앱을 배포하지 않음). 07-eks-app이 맡을 범위는 미정
  - 07-eks-app 정할 것에 추가: 이미지 저장소(ECR 리포지토리를 이 단계에서 만들지 / 고객 레지스트리), 이미지 빌드·push 주체와 경로(폐쇄망이면 ECR VPC endpoint). 06-eks-pod·07-eks-app은 계속 보류
- **2026-12-03 (EKS 클러스터·노드 분리 + CSV, 완료 · 실계정 검증·정리 완료)**
  - **단계 이름 변경 (사용자 결정, 2026-12-03)**: `05-node` → **`05-eks-node`**, `06-pod` → **`06-eks-pod`**, `07-app` → **`07-eks-app`**. 계약 경로 `/iac/<site>/05-eks-node/nodes`, state 키 `<site>/05-eks-node/terraform.tfstate`. 이 파일의 이전 기록도 새 이름으로 바꿔 둠. 테스트 계정은 옛 이름 state로 destroy한 뒤 서버를 pull하고 시험 파일·스크립트를 새 이름으로 옮김 (완료)
  - **사용자 결정**: 04-eks = 클러스터, 05-eks-node = 노드 (state·CSV 따로). 내부 대역 EKS 4칸 서브넷은 **04-eks가 모두** 만듦, base addon 버전은 **cluster.csv 열로**
  - 새 공용 모듈: `deployment/eks-pod-roles` (Pod Identity 역할, 04·05 공용. 정책 템플릿 이동), `deployment/eks-node-common` (노드그룹 서브넷 결정 + Pod·노드·Container Insights 로그 그룹). `eks-common`은 클러스터 전용 (4칸 서브넷, 컨트롤 플레인 서브넷 `cp_subnet_use`, 컨트롤 플레인 로그만)
  - **04-eks**: `eks_cluster`(tfvars) 또는 `src/cluster.csv` 한 줄 (둘 다면 plan 에러), 새 열 `control_plane_node_group`, `vpc_cni_version`·`kube_proxy_version`·`pod_identity_agent_version`. base addon 3개 + `cni` 역할. 계약 `/iac/<site>/04-eks/cluster`에 `slot_subnet_ids`·`slot_subnet_cidrs`·`base_addons`·`pod_roles` 추가. addons.tf·addon_configs.tf·opensearch.tf·placement.tf는 05-eks-node로 이동. 테스트 8개 통과
  - **05-eks-node** (신규): 노드그룹(`eks_node_groups` + `src/node_groups.csv` 합침, 같은 이름이면 에러), `src/addons.csv`(base addon 넣으면 에러), 배치(placement.tf), Pod 로그·OpenSearch 전송, eksadm kubeconfig, `eks_log_retention_days`. 계약 `/iac/<site>/05-eks-node/nodes` (base addon·cni 역할 합쳐서). 테스트 24개 통과 (새: node_groups CSV 2개, base addon 거부 1개)
  - 번호 변경: 05-pod → **06-eks-pod**, 06-app → **07-eks-app** (git mv, 문서 참조 갱신). 루트 README 단계 표, 03-opensearch README(`eks_logs_to_opensearch`는 05-eks-node), network-base 문서 주석 갱신
  - 검증: 로컬 Terraform 1.17.2 mock — 04-eks 8, 05-eks-node 24 통과, eks 관련 deployment 모듈 6개 validate 통과, `tests/nested_checks.sh` 통과. `tests/site.tftest.hcl`(77개, 오래 걸림)은 주석만 바뀌어 안 돌림
  - **실계정 배포 검증 (2026-12-03, 테스트 계정 00 → 05-eks-node 전체 apply 성공)**
    - 04-eks(42개) → 05-eks-node(51개) 분리 구조 정상. 05-eks-node가 04-eks 계약을 읽어 노드그룹·addon 생성
    - 배치 확인: 관리용 Deployment(coredns, ebs/efs controller, metrics-server, kube-state-metrics, cloudwatch manager, cert-manager·webhook·cainjector)는 mgmt 노드 2대에만, DaemonSet(fluent-bit, NFM, node-monitoring, CSI node, cloudwatch-agent)은 관리 노드 포함 3대 모두. 라벨 `iac/role`, 관리 노드 taint 정상
    - **실계정에서 고친 것** (`05-eks-node/addons.tf`): cloudwatch-observability `pin = ["manager"]` 추가 (없어서 manager Pod가 Pending → addon DEGRADED), cert-manager pin에서 `startupapicheck` 제거 (스키마에 없어 CreateAddon 400). 테스트에 cloudwatch manager 검사 추가 (05-eks-node 24개 통과)
    - **CSV 실계정 확인**: 서버에서 클러스터 값을 `04-eks/src/cluster.csv`, 노드그룹을 `05-eks-node/src/node_groups.csv`로 옮기고 tfvars에서 뺀 뒤 plan → 두 단계 모두 리소스 변경 0 (출력 `from_csv`만 바뀜). 확인 후 CSV는 서버에서 뺌 (`~/csvtest/run.sh`)
  - **정리 (2026-12-03 완료)**: `~/destroy-all.sh`로 05 → 00 역순 destroy 성공 (05: 51, 04: 42, 03-opensearch: 9, 03-compute: 24, 02-shared: 15, 01-network: 59, 00-bootstrap: 46). 남은 리소스 0 확인 (KMS 키만 7일 삭제 대기). 서버 pull(`7b6b680`) 후 시험 파일·`backend.hcl`·스크립트를 `05-eks-node`로 옮김 (옛 폴더 잔여물 `~/old-05-node/`). **test-iac 서버 중지함**
  - ⚠️ 남은 일: 이미 배포된 사이트 state 이전 절차(`removed`·`import`)는 실제 사이트가 생길 때
  - **eksadm 도구 바이너리 (사용자 결정)**: 코드(repo)에 넣고 00-bootstrap이 Terraform으로 업로드하는 안을 검토했으나 **기존안 유지** (담당자가 도구 버킷에 직접 업로드). 이유: deploy repo가 공개, GitHub 파일당 100MB 제한(k9s 실행 파일 132MB), 버전 한 벌 약 230~390MB가 이력에 계속 쌓임
    - 테스트 때만 임시로: test-iac 서버 `~/tools-prepare.sh download`(공식 배포처에서 받고 공식 체크섬 + 03-compute test.tfvars sha256 확인, `~/toolsdl/linux-amd64/`) / `upload <버킷>`. 5개(kubectl 1.37.3, helm 3.22.1, k9s 0.51.0, docker 29.10.1, awscli 2.42.5) 모두 sha256 일치 확인함
    - 실계정 검증 스크립트 `~/deploy-split.sh` (00 → 도구 업로드 → 01 → 02 → 03-compute(도구 5개) → 03-opensearch → 04-eks → 05-eks-node, 진행 `~/deploy-split.status`), 정리 `~/destroy-all.sh` (05-eks-node부터). 서버 시험 tfvars는 04-eks/05-eks-node로 나눔 (원본 `*.pre-split`)
- **2026-12-03 (05-pod 설계 시작 + 04-eks 보완 완료)**
  - **사용자 결정**
    - Pod를 **관리용(05-pod, 플랫폼)**과 **서비스용(06-app, 업무 워크로드)** 단계로 분리 (서비스용이 관리용 기반을 쓰므로 뒤 번호)
    - 노드 배치: **관리 노드가 따로 있으면 강제 분리, 없으면 같은 노드 공유**
    - L7 입구: 사이트별 **ALB만(기본) 또는 Istio** 중 선택. NGINX는 나중에 추가
  - 배치 기준 (05-pod README 3장): 설치는 모두 05-pod. 컨트롤러(AWS LB Controller, istiod)는 mgmt 노드, 트래픽이 지나가는 데이터 플레인(Istio gateway, 나중 NGINX)은 svc 노드, sidecar는 서비스 Pod와 함께
  - 04-eks 보완 구현 (`04-eks/placement.tf`), 실계정 apply 전:
    - 칸에 따라 노드 라벨 `iac/role = mgmt|svc` 자동 (eks-nodegroup `role_labels`, 사이트 labels보다 우선)
    - **사용자 결정: taint·nodeSelector 방식** — 관리 노드가 따로 있으면(mgmt + svc 노드그룹) 관리 노드에 taint `CriticalAddonsOnly=true:NoSchedule` 자동 (eks-nodegroup `role_taints`, 같은 key 사이트 taint 대체). 서비스 노드는 자동 taint 없음 (서비스별 전용 노드가 필요할 때만 사이트 `taints`). 관리용 Pod = nodeSelector(mgmt) + toleration, 서비스용 Pod = nodeSelector(svc)만. mgmt만 있으면 아무것도 안 함
    - 관리용 EKS addon(Deployment)에 nodeSelector + toleration: catalog `pin` 위치(`""`=최상위, `controller`, cert-manager는 webhook·cainjector. startupapicheck는 스키마에 없어 2026-12-03 실계정에서 제거)에 코드가 넣음, 사이트 eks_addon_configs의 같은 위치와 합침. DaemonSet은 넣지 않음
    - 계약 `cluster.placement`(separated, label_key, mgmt_selector, svc_selector, mgmt_tolerations, mgmt_taint)·`node_groups.<키>.{slot, role, labels, taints}`
    - 04-eks 테스트 22개 통과 (새 5개)
    - ⚠️ 실계정 확인 필요: addon별 pin 키 위치(describe-addon-configuration), DaemonSet(eks-node-monitoring-agent, NFM agent, CloudWatch agent)이 관리 노드 taint를 허용해 뜨는지. custom AMI 노드그룹은 라벨·taint 변경 시 노드 순차 교체
  - ~~다음 작업: EKS 클러스터·노드 분리 + CSV~~ → 위 "EKS 클러스터·노드 분리" 항목에서 완료. 아래 계획 메모는 참고용
    - 04-eks = 클러스터 (EKS 서브넷, KMS, 클러스터 역할·SG, 클러스터, OIDC, access entry, base addon 3개, 컨트롤 플레인 로그) + `src/cluster.csv`
    - 05-eks-node (신규) = 노드그룹, 라벨·taint·배치, node addon, addon Pod Identity 역할, Pod 로그 그룹, OpenSearch 전송, eksadm kubeconfig + `src/node_groups.csv`, `src/addons.csv`(04-eks에서 이동)
    - 보류 중인 05-pod → 06-eks-pod, 06-app → 07-eks-app (번호만)
    - 계약 분리: `/iac/<site>/04-eks/cluster`, `/iac/<site>/05-eks-node/nodes`. 배포된 사이트는 state 이전 필요(`removed`·`import` 블록), 지금은 테스트 계정뿐이고 지운 상태
    - 사용자에게 분리안 최종 확인 받은 뒤 시작 (단계 이름·경계)
  - 설계 초안: `05-pod/README.md`, `06-app/README.md` (코드 없음). 루트 README 단계 표 갱신
  - **05-pod·06-app은 사용자 요청으로 보류** (2026-12-03). 다시 시작할 때 이어갈 논의:
    - Helm 차트는 코드에 넣는 안 제안 (`05-pod/charts/<차트>-<버전>.tgz`, 출처·버전·SHA256 기록, Terraform helm provider가 로컬 경로로 설치) — 사용자 확정 전
    - 이미지는 git 불가 → AWS LB Controller는 리전 ECR(추가 작업 없음), Istio는 사설 ECR로 반입 필요 (pull-through cache 또는 직접 push) — 미정
    - Terraform 실행 위치: EKS API가 VPC 안 전용 → VPC 안 실행 서버 필요 (test-iac는 기본 VPC라 닿지 않음) — 미정
  - 로컬 테스트 팁: 이 PC Terraform 1.17은 scratchpad 임시 폴더(`tf117/`), provider는 `-plugin-dir`로 다른 단계 `.terraform/providers` 재사용 (새로 받으면 791MB라 느림)
- **2026-12-02 (OpenSearch 남은 확인, 완료)**: 테스트 계정에 00~04 재배포 → 확인 → 전체 destroy.
  - **Dashboards 접속 확인함**: 사용자가 브라우저로 로그인. PC에 AWS 자격 증명이 없어 test-iac SSM 포트 포워딩(8443) + PC `ssh -L 443:localhost:8443` + hosts 방식. 절차는 `03-opensearch/README.md` 10장
  - **문서 거부 원인 확인**: 앱끼리 같은 JSON 필드를 다른 형식으로 쓰면 `mapper_parsing_exception`으로 거부. 앱 `@timestamp`가 수집 시각을 덮어씀
  - **사용자 결정: A+B 적용** (04-eks `addon_configs.tf`)
    - A: `Merge_Log_Key log_processed` (CloudWatch도 같은 구조)
    - B: namespace별 인덱스 `<클러스터>-<ns>-날짜` (`eks_log_namespaces` 기준), 나머지는 `<클러스터>-_others-날짜`. Lua 없이 출력을 namespace마다 만듦
    - 실계정 재시험: 4개 Pod 80건 모두 적재, 시간 왜곡 해결
    - ⚠️ **남은 제약 표시해 둠** (`04-eks/README.md`, 사용자 요청): 같은 namespace·`_others` 안 충돌은 남음, 인덱스 수 = (ns+1) × 보관 일수, Dashboards 넓은 패턴의 "conflict" 필드, Logs Insights 경로 `log_processed.*`
  - 04-eks 테스트 17개 통과 (새 2개). 서버 test.tfvars: 01-network에 `vpce_reserved_ips = 1` 추가, 03-compute `test-os.tfvars`(eksadm 도구 kubectl만 — 새 tools 버킷엔 kubectl만 올림)
- **2026-12-02 (vpce 용량 검사 마무리, 완료)**: 코드 수정 없음.
  - 인수인계에서 의심한 "수동 `subnet_cidrs`에서 용량 검사가 안 걸림"은 재현되지 않음.
    - `expect_failures`를 빼고 돌리면 `checks.tf:116` 검사가 `vpce_capacity = 11`, endpoint 11 + 예약 1로 정확히 막음.
    - 앞서 본 "expected to fail but did not"은 커밋 전 상태에서 돌린 결과로 추정.
  - 회귀 테스트 (로컬 Terraform 1.17.2, mock) 모두 통과: `tests/` 77, `01-network/` 6, `03-opensearch/` 8, `04-eks/` 15.
  - 03-opensearch README 10장 "보완 필요" → "보완함 (`vpce_reserved_ips` + 03-opensearch 자리 검사)"으로 갱신.
  - test-iac 서버는 중지 상태. 켜면 서버 repo를 pull해서 맞출 것.
- **2026-12-02 인수인계 참고 (테스트 실행 방법, 위 항목으로 해결됨)**
  - 테스트 실행 방법 (모두 mock, AWS 접속 없음. **Terraform 1.17 이상 필요**, 이 리포는 `required_version >= 1.17`)
    - test-iac 서버(켜져 있으면): `ssh test-iac` → `~/iac/aws-iac-terraform-deploy/<폴더>`에서 `terraform init -backend=false && terraform test`
    - 로컬: Terraform 1.17을 받아 쓰기 (공식 배포본 `releases.hashicorp.com/terraform/1.17.2/`, SHA256SUMS로 확인). 이전 세션은 임시 폴더에 받아 썼으므로 남아 있지 않을 수 있음
    - `tests/site.tftest.hcl`은 run 77개라 로컬(Windows)에서 약 20~30분. 특정 run만 보려면 그 run들을 임시 `.tftest.hcl` 파일로 뽑아 `terraform test -filter=<파일>` (끝나면 임시 파일 삭제)
    - 이번 변경과 관련된 테스트: `tests/`(network-base, vpce run 2개), `01-network/`(6개), `03-opensearch/`(8개, 통과함)
  - 관련 코드 위치: `deployment/network-base/variables.tf`(`vpce_reserved_ips`), `checks.tf`(용량 검사 precondition, `vpce_capacity` local), `layout.tf`(`manual_cidrs`, `subnet_cidrs`), `outputs.tf`(계약 `endpoints.vpce_capacity`), `03-opensearch/main.tf`(`vpce_room_ok`)
  - 사용자 선호: 진행 상황을 자주 공유, 작업 마칠 때 "작업 현황 갱신하고 push", 서버 반영은 "서버에 pull"
- 2026-12-02 (vpce 용량 보완, 회귀 테스트는 위 항목에서 완료): 01-network `vpce_reserved_ips`(기본 0, 03-opensearch를 쓰면 1) 추가 → 용량 검사 `interface_endpoints + vpce_reserved_ips ≤ vpce 용량`. 계약 `endpoints.vpce_capacity`·`vpce_reserved_ips` 추가. 03-opensearch는 `vpce_capacity - interface 수 ≥ 1`이 아니면 plan에서 막음 (옛 계약은 검사 생략).
  - 테스트: 03-opensearch 8개 통과 (새 2개 포함). `tests/site.tftest.hcl`에 새 run 2개(`vpce_capacity_counts_reserved_ips`, `vpce_capacity_fits_without_reserved`) 추가했으나 **전체 77개 실행 중 네트워크 종료로 결과 미확인 (13개까지 통과)** → 다음에 `tests/`와 `01-network/` 테스트를 끝까지 돌려 확인할 것 (Terraform 1.17 필요: test-iac 서버 또는 로컬 1.17)
  - 남은 문서 작업: 03-opensearch README 10장 "보완 필요"를 "보완함(vpce_reserved_ips)"으로 갱신
- 2026-12-02 (마무리): 테스트 계정 정리 확인 — 테스트가 만든 리소스 0. 남은 것은 KMS 키(PendingDeletion, 12-09까지 자동 삭제)와 아래 보존 대상뿐. **test-iac 서버는 중지함** (다시 켜려면 콘솔 등 다른 자격 증명 필요: 이 PC에는 AWS 자격 증명이 없고 test-iac 인스턴스 역할로만 AWS를 다뤘음).
  - **삭제 금지 (사용자 지시)**: IAM 정책 `NdsManagingPolicy`, `NdsOperatingPolicy`, `sts` (계정 관리용, 우리 코드가 만든 것 아님), test-iac 관련(인스턴스 `i-04a1b8999627c6d15`, EIP `3.38.64.33`, 기본 VPC, 역할 `role-terraform-iac`)
  - test-iac 서버의 테스트 네트워크 설정 변경 (`01-network/test.tfvars`, 커밋 안 함): vpce `/28` → `/27`(`10.227.0.128/27`, `.160/27`), routable EC2 용도 지정 서브넷 `app` 추가(`10.227.0.64/28`, `.80/28`, `use = ["ec2"]`, `access = ["db","efs","cache"]` → 태그 Use-ec2·Access-*). 백업 `test.tfvars.pre-aoss`, `test.tfvars.pre-ec2`. purpose_subnets 이름에 `ec2` 등 용도 이름은 못 씀 (검사 규칙)
  - vpce `/27` 용량: AZ당 27개, 현재 interface 11 + OpenSearch 1 → 15개 여유
- 2026-12-02 (실계정 검증): 테스트 계정에 00~04 배포 → **03-opensearch·04-eks OpenSearch 전송 검증 성공** → 전체 destroy (잔여 0, KMS 키만 7일 삭제 대기). 결과는 `03-opensearch/README.md` 10장.
  - 성공: fluent-bit(EKS 애드온) → Serverless `aoss` 적재, 출력 독립성(OpenSearch 막혀도 CloudWatch 계속), drift 복구
  - **발견 (미해결)**: OpenSearch endpoint가 01-network vpce 서브넷 IP를 AZ당 1개 씀. 01-network 용량 검사(`deployment/network-base/checks.tf` vpce_capacity)가 이를 세지 않아 꽉 찬 사이트는 apply에서 실패. 테스트 환경은 서버 `01-network/test.tfvars`의 vpce를 `/28` → `/27`(10.227.0.128/27, .160/27)로 바꿔 해결 (원본 `test.tfvars.pre-aoss`). 코드 보완 방안 사용자 결정 대기
  - 미확인: Dashboards 브라우저 접속 (README 10장 절차), 문서 거부 20건 원인
  - test-iac 서버 실행 방식: SSH가 자주 끊겨 `~/run-stage.sh <apply|destroy> <단계> <var-file...>`를 nohup으로 실행하고 `<단계>/stage.status`(running|ok|fail)·`stage.log`로 확인. 역순 정리는 `~/destroy-all.sh`. 04-eks 시험 덮어쓰기 `04-eks/test-opensearch.tfvars`(백업 플랜 끔 + OpenSearch 켬), `03-opensearch/test.tfvars`
- 2026-12-02 (구현): **03-opensearch 구현 완료, 실계정 apply 검증 전.**
  - module repo: `module/analytics/aws-opensearchserverless-workload/` collection·security-policy·access-policy·lifecycle-policy·vpc-endpoint (+ README, TAGGING.md `aoss:collection`)
  - deploy: `03-opensearch/` + `deployment/opensearch-core/`, 04-eks(`eks_logs_to_opensearch`, `eks_opensearch_namespaces`, fluent-bit opensearch 출력, fluentbit 역할 `aoss:APIAccessAll`, `04-eks/opensearch.tf` data access 정책), 모든 단계 `common_variables.tf`에 `central_kms_key_arns.opensearch`, NAMING.md·README.md
  - **설계 변경**: OpenSearch VPC endpoint를 01-network VPC endpoint 서브넷·공용 SG(`endpoints.vpce_sg_id`, VPC 대역 → 443)에 둠 → 새 서브넷·SG·`Use/Access-opensearch` 태그·내부 대역 칸·01-network/03-compute 변경 모두 불필요. 접근 제어는 IAM + data access 정책. 노드는 EKS 클러스터 SG(아웃바운드 전체)로 나감
  - 이름 32자 한도: 03-opensearch 루트가 먼저 계산해 넘으면 리소스를 만들지 않고 output precondition으로 막음 (모듈 변수 검사는 문자 형식만)
  - 검증: test-iac 서버(Terraform 1.17)에서 03-opensearch 테스트 6개, 04-eks 테스트 15개(기존 13 + 새 2) 통과, 나머지 단계 validate 통과. 서버 `~/wip/`은 검사용 복사본 (git 아님)
- 2026-12-02 (PoC 후): 폐쇄망 PoC를 test-iac 서버(`ssh test-iac`, ec2-user, Terraform 1.17, 역할 role-terraform-iac)에서 실행하고 destroy 완료 (잔여 리소스 0 확인). 결과는 `03-opensearch/poc-closed-network/README.md` 맨 위.
  - **OpenSearch Serverless 확정**: 폐쇄 VPC에서 Firehose → 비공개 컬렉션 전달 성공, 정책 모두 AWS API.
  - **D 방식 불가** (Firehose Decompression이 OpenSearch 목적지 미지원) → OpenSearch 경로는 fluent-bit → Firehose (D').
  - **묶은 레코드 불가** (bulk가 깨져 다른 레코드까지 실패) → 로그 한 줄 = Firehose 레코드 하나 → 5KB 올림 과금. 앞서 계산한 비용 옵션 $55는 무효 (한 줄 300B면 월 1TB에 약 $485, us-east-1).
  - **사용자 결정: 전송 수단은 C안** (fluent-bit → OpenSearch 직접, Firehose 안 씀). 보관 출력(CloudWatch → S3)을 항상 함께 두어 OpenSearch 장애 시에도 보관 로그 유실 없음.
  - **사용자 결정: OpenSearch는 선택 기능** (기본 끔: 03-opensearch 미배포 + 04-eks `eks_logs_to_opensearch = false`).
  - **사용자 결정: 요구사항이 적어 homenic 기준으로 진행.** fluent-bit opensearch 출력 기본값은 `homenic/aws-saas-toolkit/aws-tf/modules/eks-echo/aws-for-fluent-bit`를 따름 (차이: `aoss`, 날짜별 인덱스 `eks-<클러스터>`, Pod 로그만, 비밀번호 인증 안 씀). homenic의 일반 도메인 모듈과 Serverless IAM 권한 방식(`aoss:CreateIndex` 등을 IAM에 넣음 → 403 예상, IAM에는 `aoss:APIAccessAll`)은 따르지 않음.
  - 비용 모드(Pod 로그를 CloudWatch 대신 S3 직접)는 이번에 만들지 않음 (설계 부록 B).
  - 설계 초안 `03-opensearch/README.md`를 위 내용으로 다시 쓰고 가독성 정리 (본문 1~9장 + 부록 A~C).
  - test-iac 서버: 두 repo가 `~/iac/`에 있음. module repo는 읽기 전용 deploy key(`~/.ssh/gh_module`, Host `github-module`)로 pull. deploy repo는 HTTPS(공개).
- 2026-12-02: 03-opensearch 설계 초안(`03-opensearch/README.md`)과 폐쇄망 PoC(`03-opensearch/poc-closed-network/`) 작성. 코드 구현·배포는 아직 없음.
  - 설계 원칙 3가지를 위 "설계 원칙"에 추가 (번호, 네트워크, Lambda 지양). 설계할 때 반드시 확인.
  - 결정:
    - 03-opensearch는 00·01·02만 읽음 (03 번호 유지). 04-eks는 03-opensearch의 Firehose ARN만 읽음.
    - 설정용 Lambda 안(C안)은 Lambda 지양 원칙으로 폐기.
    - EKS 로그 수집은 04-eks `eks_pod_log_destination`으로 선택: `cloudwatch`(기본, D 방식) / `firehose`(비용 옵션: fluent-bit → Firehose → OpenSearch + S3 전체 저장, CloudWatch 미경유). homenic식 fluent-bit → OpenSearch 직접은 쓰지 않음 (S3 보관 경로 끊김, 유실).
    - 비용 옵션은 Firehose 5KB 올림 과금 때문에 fluent-bit `simple_aggregation`을 항상 켬. 월 1TB 기준 약 $610 → $55 (us-east-1, OpenSearch 제외).
    - 1차 범위는 EKS 로그. S3 전용 로그(ALB·NLB, Flow Logs, CloudTrail, S3 접근 로그)는 범위 밖.
  - OpenSearch 형태: **Serverless 제안** (보관·권한·네트워크가 모두 AWS API라 REST API·Lambda·eksadm 불필요). 일반 도메인은 ISM·역할 매핑이 REST API만이라 eksadm 실행 위치가 필요 → 나중에 필요한 사이트가 생기면 `opensearch_type` 선택형 + `04-opensearch-config` 단계로 추가 (지금은 Serverless 한 벌만, 분기 자리만 둠).
  - Serverless 단점: slow·audit 로그 없음, 수동 스냅샷 불가, Firehose → 비공개 컬렉션 경로가 문서에 명시되지 않음 → **PoC로 확인 중**.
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
  1. ~~vpce 용량 검사 마무리~~ (2026-12-02 완료)
  2. ~~Dashboards 접속 확인, 문서 거부 원인~~ (2026-12-02 완료, A+B 적용)
  3. 06-eks-pod (보류 중, 전 05-pod): 기본 StorageClass(현재 클러스터에 없음), Helm(LB Controller 등), 워크로드. addon은 이미 04-eks·05-eks-node에 있음.
  - 기타:
    - 테스트 계정 정리 스크립트 수정. AWS Backup의 EKS 복구 지점은 부모(composite)를 지우기 전에 하위 복구 지점부터 지워야 한다.
    - NAT 경로(internal → private NAT) 실계정 검증. TGW가 있는 환경이 필요하다.
