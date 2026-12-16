# config — 환경별 파이프라인 값

```
config/
  accounts.csv         환경 ↔ 계정 매핑 (config/accounts.example.csv 참고)
  <환경>/              dev, stg, prd
    <단계>.tfvars      단계 값. 단계 폴더의 terraform.tfvars(예시)를 복사해 실제 값으로 바꿈
    policy.json        conftest 정책 값 (없으면 config/example/policy.json = 폐쇄망)
  example/policy.json  정책 값 예시
```

## accounts.csv (환경 ↔ 계정)

| 열 | 내용 |
|---|---|
| `env` | `dev`, `stg`, `prd` (파이프라인 ENV 드롭다운, 공통 입력 `environment`와 같은 값) |
| `account_id` | 대상 계정 ID (12자리). assume 뒤 실제 계정과 다르면 멈춤 |
| `region` | 리전 (비우면 `ap-northeast-2`) |
| `role_name` | 대상 계정 실행 역할 이름 (00-bootstrap `deploy_mode = "service"` 출력 `deploy_mode.exec_role`). 비우면 Runner 역할 그대로 (Runner와 같은 계정, `with_cicd`) |
| `state_bucket` | 대상 계정 state 버킷 (00-bootstrap `<접두어>-s3-tfstate-01`) |
| `auto_apply` | `true`면 웹 실행 `APPLY_MODE = auto` 허용 (검사 통과 시 바로 apply·destroy). 운영은 `false` |
| `memo` | 설명 (선택). **쉼표를 쓰지 않음** |

- 열 순서는 자유 (머리글 이름으로 찾음). `#`로 시작하는 줄은 건너뜀. 한 환경은 한 줄만
- 파이프라인 확인 (plan·apply 때마다)
  1. 실행 역할 assume → 실제 계정 ID = `account_id`
  2. 계정의 00-bootstrap `naming.env`(Parameter Store `/iac/_account/00-bootstrap/naming`, 처음 배포 때 코드가 기록) = ENV → 다르면 멈춤 (운영 계정에 개발 설정이 들어가는 것을 막음)
  3. Terraform에 `-var environment=<ENV>` (tfvars 값보다 우선) → Environment 태그, 리소스 CSV 환경별 파일
- state 키: `<환경>/<단계>/terraform.tfstate`

## 리소스 CSV 환경별 파일

CSV 입력(`02-s3/src/buckets.csv`, `03-database/src/databases.csv`, `04-eks/src/cluster.csv`, `05-eks-node/src/node_groups.csv`·`addons.csv`, `deployment/*/src/*sg_rules.csv` 등)은 환경마다 다르게 둘 수 있습니다.

```
03-database/src/
  databases.csv        공통 (환경 파일이 없을 때)
  databases.dev.csv    dev
  databases.prd.csv    prd
```

- 읽는 순서: `<이름>.<환경>.csv` → 없으면 `<이름>.csv` (`deployment/csv-file`)
- `<이름>.<dev·stg·prd·example이 아닌 값>.csv`가 있으면 plan을 막음 (예: 오타 `databases.prod.csv`)
- 환경 파일은 공통 파일을 **통째로 대신**합니다 (합치지 않음). 공통 줄도 환경 파일에 같이 적습니다

## 그 밖

- 파이프라인은 단계 폴더의 `terraform.tfvars`(예시)를 지우고 `config/<환경>/<단계>.tfvars`만 씁니다. 빠진 값이 예시 값으로 들어가지 않도록 **전체를 복사**해서 고칩니다.
- `<단계>.tfvars`가 있는 단계만 그 환경의 plan 대상입니다 (MR 자동 plan). `accounts.csv`가 바뀌면 모든 환경, `config/<환경>/policy.json`이 바뀌면 그 환경의 모든 단계를 plan·검사합니다.
- `policy.json`의 `allow_public`: 01-network `enable_public = true` 환경만 `true`.
- 이 repo(GitHub)는 공개입니다. `accounts.csv`와 실제 환경 폴더는 **고객 GitLab에만** 둡니다 (여기에는 예시만).
