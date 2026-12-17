# GitLab 파이프라인

서비스 계정 workload를 DevOps 계정 GitLab Runner에서 Terraform으로 배포합니다.
파일: [.gitlab-ci.yml](../.gitlab-ci.yml), [pipeline.sh](pipeline.sh), [prepare_tools.sh](prepare_tools.sh), [versions.env](versions.env), [policies/](../policies/), [config/](../config/)

## 흐름

| 실행 | check | plan | verify | apply |
|---|---|---|---|---|
| **MR** | 바뀐 단계 fmt·validate·mock 테스트 | 바뀐 단계 × `config/<환경>/<단계>.tfvars`가 있는 환경 | conftest 정책, Trivy | 없음 |
| **웹 실행** (Build > Pipelines > Run pipeline) | 고른 단계 | `ENV`(dev·stg·prd)·`STAGE` 하나 | conftest 정책, Trivy (ACTION = destroy면 안 함) | `ACTION` = apply·destroy, **기본 브랜치**, `APPLY_MODE` = manual(사람이 눌러야 실행, 기본) · auto(검사 통과 시 바로 실행) |

- 바뀐 단계: MR에서 바뀐 `NN-*/` 폴더와 `config/*/<단계>.tfvars`. 공용 코드(`deployment/`, `ci/`, `policies/`, `tests/`, `.gitlab-ci.yml`)가 바뀌면 모든 단계를 검사하고, `deployment/`·`tests/`가 바뀌면 repo 전체 조합 테스트(`tests/`)도 돌립니다. `config/accounts.csv`가 바뀌면 모든 환경, `config/<환경>/policy.json`이 바뀌면 그 환경의 모든 단계(`.tfvars`가 있는 것)를 plan·검사하고, `config/example/policy.json`이 바뀌면 자기 `policy.json`이 없는 환경 모두를 plan·검사합니다.
- 환경 ↔ 계정: `config/accounts.csv` 한 줄 (계정 ID, 리전, 실행 역할, state 버킷, auto_apply). plan·apply마다 assume 뒤 실제 계정 = `account_id`, 계정 00-bootstrap `naming.env` = ENV인지 확인하고, Terraform에 `-var environment=<ENV>`를 넘깁니다 (리소스 CSV 환경별 파일 `<이름>.<환경>.csv`도 이 값으로 고름). 자세한 것은 [config/README.md](../config/README.md).
- apply는 plan job이 만든 plan 파일을 **그대로** 적용합니다 (apply 때 plan을 다시 만들지 않음). destroy는 `plan -destroy` 파일을 `tf-destroy` job으로 적용합니다 (하는 일은 `tf-apply`와 같고 화면에서 구분되게 이름만 나눔). 웹 실행 파이프라인 이름은 `<ACTION> · <ENV> · <STAGE> (<APPLY_MODE>)`, destroy는 `DESTROY · …`로 목록에서 바로 구분됩니다.
  - plan job은 plan 파일과 함께 Lambda zip(`deployment/*/.build/`, plan 때 `archive_file`이 만듦)도 넘깁니다. 없으면 apply가 zip을 못 찾아 실패합니다 (2026-12-15 실계정).
- 자동 apply (`APPLY_MODE = auto`): apply는 plan·conftest·Trivy가 모두 통과하면 `tf-apply`, destroy는 plan이 통과하면 `tf-destroy` job이 바로 실행됩니다 (destroy는 정책·보안 검사 없음: 만드는 코드를 보는 검사라 의미가 없고, 검사 규칙 변경으로 지우기가 막히지 않게. 사용자 결정 2026-12-17). **`config/accounts.csv`에서 `auto_apply = true`인 환경만** 허용하고, 아닌 환경에서 auto를 고르면 그 job이 멈춥니다 (아무것도 바꾸지 않음). 개발·테스트 환경만 켜고 운영(prd)은 `false`로 둡니다.
- 같은 환경·단계 apply는 동시에 하나만 (`resource_group`).
- plan 파일(artifact)은 민감한 값이 있을 수 있어 3일만 보관하고 Developer 이상만 받을 수 있습니다.

## 도구: 도구 버킷(S3)에서 받기

Runner는 폐쇄망이라 인터넷에서 받지 못합니다. 참고 방식대로 job이 시작할 때 도구 버킷에서 받습니다 (`aws s3api get-object`).

| 도구 | 도구 버킷 경로 |
|---|---|
| terraform | `terraform/<버전>/linux-amd64/terraform.zip` |
| provider (모든 단계) | `terraform-providers/registry.terraform.io/<namespace>/<type>/terraform-provider-<type>_<버전>_linux_amd64.zip` |
| conftest | `conftest/<버전>/linux-amd64/conftest.tar.gz` |
| trivy | `trivy/<버전>/linux-amd64/trivy.tar.gz` |

- provider는 filesystem mirror로만 설치합니다 (registry 접속 안 함). 단계 폴더·`tests/`에 커밋한 `.terraform.lock.hcl`(linux_amd64·windows_amd64 해시)과 다르면 `init -lockfile=readonly`가 멈춥니다.
- provider 버전을 올리면: `terraform providers lock -platform=linux_amd64 -platform=windows_amd64`로 잠금 파일을 갱신해 커밋한 뒤 `ci/prepare_tools.sh download·upload`로 mirror를 다시 올립니다 (mirror는 잠금 파일 버전을 받음).
- 버전과 sha256은 [versions.env](versions.env) (기본값 = 공식 배포처 값). job이 받은 파일의 sha256을 확인하고, 다르거나 **비어 있으면 멈춥니다**. 처음 준비할 때만 CI 변수 `ALLOW_UNVERIFIED_TOOLS=true`로 확인을 건너뜀 (값을 넣은 뒤 변수 삭제).

준비 (구축 담당자):

```bash
# 인터넷 되는 PC (terraform 필요, module repo가 옆 폴더에 있어야 함)
ci/prepare_tools.sh download          # .ci-tools/ 에 받고 공식 sha256 확인
# (반입)
ci/prepare_tools.sh upload <도구 버킷> # 도구 버킷에 올리고 sha256 출력 → versions.env에 넣음
```

provider 버전을 바꾸면(단계 `versions.tf`) 다시 download·upload 합니다.

## 처음 설정

1. **GitLab 프로젝트**: 이 repo와 module repo를 고객 GitLab에 올림
2. **job 토큰 허용**: module 프로젝트 > Settings > CI/CD > Job token permissions에 이 프로젝트 추가 (job이 `CI_JOB_TOKEN`으로 module repo를 받음. 개인 토큰 안 씀)
3. **CI/CD 변수** (이 프로젝트 > Settings > CI/CD > Variables)

   | 변수 | 값 |
   |---|---|
   | `TF_CI_IMAGE` | job 이미지. aws cli, git, unzip, tar, bash, sha256sum이 있어야 함 (DevOps ECR에 올린 이미지) |
   | `TOOLS_BUCKET` | DevOps 계정 도구 버킷 (cicd repo 00-bootstrap `<접두어>-s3-tools-01`) |
   | `MODULE_PROJECT` | module repo 경로 (예: `iac/aws-iac-terraform-module`) |
   | `MODULE_REF` | module repo 브랜치·태그 (기본 `main`) |

4. **Runner**: 태그 `terraform` (cicd repo `03-runner`가 만듦: docker executor, 사설 CA 신뢰). Runner 역할에 필요한 권한
   - 도구 버킷 읽기
   - 서비스 계정 실행 역할 `sts:AssumeRole`
5. **서비스 계정 실행 역할**: DevOps Runner 역할만 신뢰. 역할 이름은 `config/accounts.csv`의 `role_name` (비우면 Runner 역할 그대로, Runner와 같은 계정)
6. **환경 값**: [config/README.md](../config/README.md)
7. 기본 브랜치 보호: apply는 기본 브랜치에서만 되므로, 기본 브랜치 merge 권한이 곧 배포 권한입니다 (Settings > Repository > Protected branches)

## 정책 (conftest)

[policies/closed_network.rego](../policies/closed_network.rego). plan JSON에서 만들거나 바꾸는 리소스만 검사합니다.

| 규칙 | 적용 |
|---|---|
| 인터넷 게이트웨이, public NAT, EIP, 인터넷용 LB, 서버·시작 템플릿 public IP, 서브넷 public IP 자동 할당 금지 | 폐쇄망 환경 (`config/<환경>/policy.json` `allow_public` 없음·false) |
| 관리 포트(22·3389)를 0.0.0.0/0·::/0에 열기 금지 | 모든 환경 |

정책 테스트: `conftest verify -p policies`

## 보안 검사 (Trivy)

plan JSON을 `trivy config`로 검사합니다. 기본은 CRITICAL만 실패 (`TRIVY_SEVERITY` 변수로 바꿈). 폐쇄망이라 검사 규칙은 trivy 안에 든 것만 씁니다 (`--skip-check-update`). 예외는 [.trivyignore](../.trivyignore)에 이유와 함께.

## 알아 둘 것

- **00-bootstrap**: state 버킷을 이 단계가 만듭니다. 처음 한 번은 로컬에서 apply하고 state를 버킷으로 옮긴 뒤부터 파이프라인으로 실행합니다.
- **폐쇄망 endpoint**: job의 terraform은 DevOps VPC endpoint로 AWS API를 부릅니다. 모든 단계 공통으로 `ec2`, `kms`, `tagging`이 필요하고, 단계마다 그 서비스의 endpoint가 더 필요합니다 (cicd repo `03-runner/README.md` "폐쇄망 endpoint"). **IAM·Route 53은 서울 리전에 endpoint가 없어** VPC 밖으로 나가야 합니다 (실계정 확인 2026-12-08). Runner 외부 출구는 cicd repo 03-runner tfvars `egress`: 폐쇄망은 고객 프록시(`egress.proxy.url`, 기본), 폐쇄망이 아니면 NAT(`mode = "nat"`). 프록시는 Runner가 job 환경 변수(`HTTPS_PROXY`·`NO_PROXY`)로 넣으므로 이 repo 코드·tfvars는 바꾸지 않습니다. endpoint가 빠지면 provider가 재시도하다 job 시간 제한까지 멈추므로, 확인할 때는 CI 변수 `AWS_MAX_ATTEMPTS`(예: 5)를 둡니다.
- **06-eks-pod·07-eks-app**: kubernetes·helm provider가 EKS API에 접속합니다. Runner에서 EKS API(private endpoint)로 가는 경로(TGW)와 권한(access entry)이 있어야 합니다.
- MR plan은 대상 계정에 읽기 접근을 합니다. MR 작성자가 실행 역할로 plan을 볼 수 있다는 뜻이니, 프로젝트 권한을 그에 맞게 둡니다.
