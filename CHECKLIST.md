# 배포 전 체크리스트

GitLab 파이프라인(DevOps 계정 Runner)으로 서비스 계정에 배포하기 전에 준비할 것입니다. 배포 방식(`deploy_mode`)마다 해당하는 칸만 봅니다.

- **A** = DevOps 계정 (cicd repo: GitLab, Runner, TGW), **B** = 서비스 계정 (이 repo)
- `with_cicd`(한 계정)는 A = B입니다. RAM 공유·초대 수락 칸은 건너뜁니다.
- 코드 밖 요청(네트워크팀·중앙 계정)은 [README.md](README.md) "사전 요청 사항"에 있습니다.
- 표시: 🔵 처음 한 번, 🟢 환경(dev·stg·prd)마다, 🟠 단계에 따라

## 1. 정할 것 (고객·담당자와)

- [ ] 🔵 환경과 계정 매핑: dev·stg·prd를 어느 계정에 둘지 (한 환경 = 한 계정 한 줄, `config/accounts.csv`)
- [ ] 🔵 이름 접두어 `<회사>-<서비스>-<환경>`: `00-bootstrap` `naming`의 `env`는 **dev·stg·prd 중 하나이고 파이프라인 ENV와 같아야 함**. S3 버킷 이름은 전 세계에서 하나뿐이므로 다른 계정과 겹치지 않게 정함
- [ ] 🔵 대역: 서비스 VPC routable 대역이 DevOps VPC, 그 계정의 기존 VPC, 사내망과 겹치지 않음
- [ ] 🔵 B 계정 공통 설정 (`deploy_mode = "service"`면 기본으로 모두 관리): EBS 기본 암호화·키, IMDSv2 기본, S3 계정 퍼블릭 차단, Backup 리전 설정, RDSOSMetrics 로그 그룹, CloudTrail
  - 계정을 다른 팀·서비스와 같이 쓰면 계정 전체에 적용되므로 소유자와 합의 → 안 하면 `manage_*` false, `cloudtrail.enabled` false
  - 조직 CloudTrail이 이미 기록하면 `cloudtrail.enabled = false`
  - CloudWatch Logs 계정 구독(`enable_log_subscription`)은 **기본 켬** (with_cicd 제외) → 그 계정의 **모든 로그 그룹**을 내보냄 (다른 팀 로그 포함). 같이 쓰는 계정이면 소유자와 합의, 안 하면 `false`
- [ ] 🟢 자동 apply 허용 환경 (`accounts.csv` `auto_apply`): 개발·테스트만 `true`, 운영(prd)은 `false`

## 2. DevOps 계정 A (cicd repo)

- [ ] 🔵 cicd 00-bootstrap → 01-network → 02-registry → 02-gitlab → 03-runner 배포 (cicd repo README·HANDOFF)
- [ ] 🔵 도구 버킷(`<접두어>-s3-tools-01`)에 올림
  - GitLab·Runner 패키지 (`02-gitlab/scripts/gitlab_package.sh`, `03-runner/scripts/runner_package.sh`)
  - 파이프라인 도구 (이 repo `ci/prepare_tools.sh download` → `upload`), 출력 sha256을 `ci/versions.env`에 넣음
- [ ] 🔵 Runner job 이미지 push (`03-runner/scripts/ci_image.sh`) → GitLab CI 변수 `TF_CI_IMAGE`
- [ ] 🔵 GitLab: module·deploy 프로젝트, CI 변수(`TF_CI_IMAGE`, `TOOLS_BUCKET`, `MODULE_PROJECT`, `MODULE_REF`), module 프로젝트 job token 허용 목록에 deploy 프로젝트, Runner 토큰을 Secrets Manager(`<접두어>-sm-runnertoken-01`)에 넣음, 기본 브랜치 보호
- [ ] 🟢 cicd 01-network `service_accounts`에 B 계정 ID → TGW RAM 공유 (출력 `tgw.share_arn`)
- [ ] 🟢 cicd 03-runner `execution_role.arns`에 B 실행 역할 ARN (B 00-bootstrap 출력 `deploy_mode.exec_role`)
- [ ] 🟠 **06 관리용 이미지·Helm 차트는 A 중앙 ECR에** (사용자 결정 2026-12-17: CI/CD를 구성하면 중앙 `mgmt/`, CI/CD가 없는 standalone만 계정마다 자기 ECR). **07 앱 이미지는 각 서비스 계정 ECR `svc/app/<서비스>/<이름>`** (중앙에 넣지 않음)
  - cicd 02-registry `src/repositories.csv`에 06 README 4·9장 경로를 넣고 apply (06 구성요소 전체는 `repositories.example.csv`) → A에 한 번 반입
  - B를 01 `service_accounts`에 넣은 뒤 **02-registry도 다시 apply** → 저장소 정책·KMS 키 정책에 B 계정이 들어감

## 3. 서비스 계정 B

- [ ] 🟢 B에 처음 들어갈 자격 증명 (00-bootstrap은 파이프라인이 아니라 작업자가 실행: state 버킷을 이 단계가 만들기 때문)
- [ ] 🟢 00-bootstrap: `deploy_mode = "service"`, `cicd_runner.account_id` = A → 실행 역할 `<접두어>-role-terraform-01`(A의 `*-role-runner-01`만 신뢰), state 버킷, 도구 버킷, `naming` 기록
- [ ] 🟢 **TGW 공유 초대 수락** (Organizations의 RAM 조직 공유가 꺼져 있으면 필요. 2026-12-16 실계정: 같은 조직이어도 `PENDING`)
  ```bash
  aws ram get-resource-share-invitations --query "resourceShareInvitations[?status=='PENDING']"
  aws ram accept-resource-share-invitation --resource-share-invitation-arn <초대 ARN>
  aws ec2 describe-transit-gateways   # A의 TGW가 보이면 됨
  ```
  - 또는 관리 계정에서 RAM 조직 공유를 켬 (`aws ram enable-sharing-with-aws-organization`) → 같은 조직 계정은 수락 없이 공유
- [ ] 🟠 04-eks eksadm 도구를 B 도구 버킷에 올림 (`deployment/ec2-eksadm/README.md`)
- [ ] 🟠 06 이미지·Helm 차트는 **A 중앙 ECR에서 교차 계정 pull** (B ECR에 넣지 않음, 2장). 06 `image_registry` = A 02-registry `url_prefix` (`<A>.dkr.ecr.<리전>.amazonaws.com/mgmt`, 저장소 접두어 `mgmt/<출처>/...`)
- [ ] 🟠 07 앱 이미지는 **B ECR `svc/app/<서비스>/<이름>`에** 올림 (07 `image_registry`를 비워 두면 B ECR `svc`. 06 Kyverno `restrict-registries`가 B `svc`를 자동 허용)
  - 06은 같은 리전 다른 계정 ECR도 plan에서 이미지 유무를 확인 (저장소가 없으면 plan이 RepositoryNotFound로 멈춤)
  - B VPC endpoint 정책을 제한했다면 A 계정 ECR 허용 (`ecr.api`·`ecr.dkr`·S3)
- [ ] 🟠 AMI: 공개 AMI이거나 B에 공유된 AMI (03-compute, 04-eks eksadm, 05 custom AMI)

## 4. 파이프라인 설정 (고객 GitLab deploy 프로젝트에만, 공개 repo에 올리지 않음)

- [ ] 🟢 `config/accounts.csv` 한 줄: `env, account_id, region, role_name, state_bucket, auto_apply` ([config/README.md](config/README.md))
- [ ] 🟢 `config/<환경>/<단계>.tfvars`: 단계 `terraform.tfvars`를 **전체 복사**해 고침 (빠진 값이 예시로 들어가지 않게)
  - 01-network: `tgw_id`(A의 TGW), `corp_cidrs`에 DevOps VPC 대역
  - 04-eks: `eks_cluster.admin_role_arns`에 B 실행 역할 (06·07을 Runner에서 실행할 때)
  - 06-eks-pod: `image_registry` = A 중앙 ECR `url_prefix` (2장). 07-eks-app: `image_registry` 비워 둠 (B ECR `svc`)
  - 다른 계정 ARN(콘솔 역할 등)은 B 계정 것으로
- [ ] 🟢 `config/<환경>/policy.json` (`allow_public`: 01 `enable_public = true` 환경만 true)
- [ ] 🟠 리소스 CSV: 환경마다 다르면 `<이름>.<환경>.csv`, 같으면 `<이름>.csv` (`<이름>.prod.csv` 같은 모르는 환경 이름은 plan에서 막힘)
- [ ] 🟠 04-eks Runner → EKS API: `deployment/eks-common/src/sg_rules.csv`에 Runner 서브넷 → 443

## 5. 단계 사이에 할 것

- [ ] 🟠 04-eks 뒤: cicd 01-network `dns_from_sites`에 `{ <이름> = { site = <B 사이트>, account_id = <B> } }` → cicd 01-network apply → 06·07을 Runner에서 실행 가능 (2026-12-17)
  - 값(EKS endpoint 이름, B Resolver inbound IP)은 B 04-eks가 `/iac/<site>/04-eks/dns-forward`에 남기고 RAM으로 A에 공유 → **손으로 옮겨 적지 않음**
  - 조건: B 00-bootstrap `deploy_mode = "service"`, B 01-network `resolver_inbound.enabled = true` (B 04 출력 `dns_forward`로 확인)
  - **A에서 공유 초대 수락** (RAM 조직 공유가 꺼져 있으면. 3장 TGW와 반대 방향): `aws ram get-resource-share-invitations` → `accept-resource-share-invitation` (공유 이름 `<B 접두어>-ram-dnsfwd-01`)
  - 클러스터를 새로 만들면 cicd 01-network만 다시 apply (값은 자동)
- [ ] 🟠 06 전: 이미지·차트 반입 확인

## 6. 지울 때

- 파이프라인 `ACTION = destroy`로 번호 역순 (07 → 01), 00-bootstrap은 작업자가 마지막에
- **04-eks를 지우기 전에** cicd 01 `dns_from_sites`(또는 `dns_forwards`)에서 그 클러스터 줄을 빼고 cicd 01 apply (공유 파라미터가 먼저 사라지면 cicd 01 plan이 `ParameterNotFound`로 멈춤), `service_accounts`·`execution_role.arns`에서 B를 뺌 (계정을 더 쓰지 않을 때)
- A 중앙 ECR 이미지는 02-registry destroy 때 저장소와 같이 지워짐 (삭제 보호가 켜져 있으면 막힘) (B를 더 쓰지 않으면 01 `service_accounts`에서 빼고 02-registry 다시 apply)
- 계정 공통 설정은 destroy 뒤 확인: EBS 기본 암호화·기본 키, IMDS, S3 계정 퍼블릭 차단은 Terraform이 원래대로 돌림. **Backup 리전 설정(대상 유형 켜기)은 destroy해도 그대로 남음** (Terraform이 state에서만 뺌) → 배포 전에 `aws backup describe-region-settings` 값을 저장해 두고 지운 뒤 `update-region-settings`로 되돌림 (2026-12-16 B 계정에서 확인. 유형 이름이 바뀐 것 주의: `RedshiftServerless` → `Redshift Serverless`, `SAPHANAonAmazonEC2` → `SAP HANA on Amazon EC2`, `StorageGateway` → `Storage Gateway`)
