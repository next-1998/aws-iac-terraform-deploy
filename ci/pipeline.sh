#!/bin/bash
# GitLab 파이프라인 실행 스크립트 (.gitlab-ci.yml의 각 job이 부름)
#   ci/pipeline.sh check     fmt·validate·mock 테스트 (AWS 접근 없음)
#   ci/pipeline.sh plan      대상(환경·단계)마다 plan → .plans/<환경>/<단계>/
#   ci/pipeline.sh policy    conftest 정책 검사 (plan JSON, policies/)
#   ci/pipeline.sh security  Trivy 보안 검사 (plan JSON)
#   ci/pipeline.sh apply     plan 파일 그대로 apply (웹 실행, 기본 브랜치. APPLY_MODE=auto는 accounts.csv auto_apply=true 환경만)
#
# 도구는 참고 방식대로 도구 버킷(DevOps 계정, Runner 역할)에서 받습니다:
#   aws s3api get-object --bucket $TOOLS_BUCKET --key <도구>/<버전>/linux-amd64/<파일>
# 대상 계정: config/accounts.csv의 ENV 줄(account_id, role_name)로 assume → 계정 ID·00-bootstrap naming.env가 ENV와 맞는지 확인 (role_name 비우면 Runner 역할 그대로).
set -euo pipefail

ROOT=${CI_PROJECT_DIR:-$(cd "$(dirname "$0")/.." && pwd)}
cd "$ROOT"
. ci/versions.env

BIN="$ROOT/.ci-bin"
MIRROR="$ROOT/.ci-providers"
PLANS="$ROOT/.plans"
export PATH="$BIN:$PATH"
export TF_IN_AUTOMATION=1 TF_INPUT=0

log() { echo "== $*"; }
die() { echo "[오류] $*" >&2; exit 1; }

############################################################
# 도구 (S3)
############################################################
s3_get() { # <키> <저장 파일> <sha256 또는 빈 값>
  [ -n "${TOOLS_BUCKET:-}" ] || die "TOOLS_BUCKET CI 변수가 없습니다 (DevOps 계정 도구 버킷 이름)"
  aws s3api get-object --bucket "$TOOLS_BUCKET" --key "$1" "$2" >/dev/null || die "도구 버킷에 없음: s3://$TOOLS_BUCKET/$1 (ci/prepare_tools.sh upload 확인)"
  if [ -n "$3" ]; then
    echo "$3  $2" | sha256sum -c --quiet - || die "sha256 불일치: $1 (ci/versions.env 확인)"
  elif [ "${ALLOW_UNVERIFIED_TOOLS:-}" = true ]; then
    # 처음 준비할 때만 (upload 출력 값을 versions.env에 넣기 전). 넣은 뒤에는 CI 변수를 지울 것
    echo "[경고] $1 sha256 확인 안 함 (ALLOW_UNVERIFIED_TOOLS=true)"
  else
    die "$1 sha256이 ci/versions.env에 없습니다. 확인 없이 실행하지 않습니다 (처음 준비할 때만 CI 변수 ALLOW_UNVERIFIED_TOOLS=true)"
  fi
}

setup_terraform() {
  mkdir -p "$BIN" "$MIRROR"
  if ! terraform version 2>/dev/null | grep -q "v$TERRAFORM_VERSION"; then
    s3_get "terraform/$TERRAFORM_VERSION/linux-amd64/terraform.zip" /tmp/terraform.zip "$TERRAFORM_SHA256"
    unzip -oq /tmp/terraform.zip terraform -d "$BIN" && rm -f /tmp/terraform.zip
  fi
  # provider: 도구 버킷의 mirror를 받아 filesystem mirror로만 설치 (인터넷 registry 안 씀)
  aws s3 sync --only-show-errors "s3://$TOOLS_BUCKET/terraform-providers/" "$MIRROR/"
  cat > "$ROOT/.ci-terraformrc" <<RC
provider_installation {
  filesystem_mirror {
    path    = "$MIRROR"
    include = ["*/*/*"]
  }
}
RC
  export TF_CLI_CONFIG_FILE="$ROOT/.ci-terraformrc"
  terraform version | head -1
}

setup_conftest() {
  mkdir -p "$BIN"
  s3_get "conftest/$CONFTEST_VERSION/linux-amd64/conftest.tar.gz" /tmp/conftest.tar.gz "$CONFTEST_SHA256"
  tar -xzf /tmp/conftest.tar.gz -C "$BIN" conftest && rm -f /tmp/conftest.tar.gz
  conftest --version | head -1
}

setup_trivy() {
  mkdir -p "$BIN"
  s3_get "trivy/$TRIVY_VERSION/linux-amd64/trivy.tar.gz" /tmp/trivy.tar.gz "$TRIVY_SHA256"
  tar -xzf /tmp/trivy.tar.gz -C "$BIN" trivy && rm -f /tmp/trivy.tar.gz
  trivy --version | head -1
}

# module repo: 단계 코드가 ../aws-iac-terraform-module 상대 경로로 씀 → 같은 GitLab에서 job 토큰으로 받음
#   module 프로젝트 > Settings > CI/CD > Job token permissions에 이 프로젝트를 허용해야 함
checkout_module() {
  local dest="${ROOT%/*}/aws-iac-terraform-module"
  [ -n "${MODULE_PROJECT:-}" ] || die "MODULE_PROJECT 변수가 없습니다 (예: iac/aws-iac-terraform-module)"
  rm -rf "$dest"
  [ -n "${CI_SERVER_TLS_CA_FILE:-}" ] && export GIT_SSL_CAINFO="$CI_SERVER_TLS_CA_FILE" # 사설 CA (self_signed)
  git clone -q --depth 1 --branch "${MODULE_REF:-main}" \
    "https://gitlab-ci-token:${CI_JOB_TOKEN}@${CI_SERVER_HOST}${CI_SERVER_PORT:+:$CI_SERVER_PORT}/${MODULE_PROJECT}.git" "$dest" \
    || die "module repo를 받지 못함: $MODULE_PROJECT ($MODULE_REF). job 토큰 허용 확인"
  log "module $MODULE_PROJECT@${MODULE_REF:-main} $(git -C "$dest" rev-parse --short HEAD)"
}

############################################################
# 대상
############################################################
all_stages() { for d in [0-9][0-9]-*/; do if [ -f "$d/versions.tf" ]; then echo "${d%/}"; fi; done; }

# 환경 ↔ 계정 매핑: config/accounts.csv (예시 config/accounts.example.csv)
#   env,account_id,region,role_name,state_bucket,auto_apply  (열 순서는 자유, 머리글 이름으로 찾음)
ACCOUNTS="config/accounts.csv"
ENVS_ALLOWED="dev stg prd" # common_variables.tf environment 검사와 같게

# <env> → "account_id region role_name state_bucket auto_apply" (빈 칸은 -)
account_row() {
  [ -f "$ACCOUNTS" ] || die "$ACCOUNTS 없음 (config/accounts.example.csv 참고, 고객 GitLab에만 둠)"
  awk -F, -v e="$1" '
    { gsub(/\r/, ""); for (i = 1; i <= NF; i++) { gsub(/^[ \t]+|[ \t]+$/, "", $i) } }
    NR == 1 { for (i = 1; i <= NF; i++) col[$i] = i; next }
    /^#/ || NF == 0 { next }
    $col["env"] == e {
      n++
      printf "%s %s %s %s %s\n", v($col["account_id"]), v($col["region"]), v($col["role_name"]), v($col["state_bucket"]), v($col["auto_apply"])
    }
    function v(x) { return x == "" ? "-" : x }
    END { if (n != 1) exit 1 }' "$ACCOUNTS" || die "$ACCOUNTS에 env=$1 줄이 하나여야 함"
}

# 파이프라인 대상 환경: accounts.csv에 있고 config/<env>/ 폴더가 있는 것
envs() {
  [ -f "$ACCOUNTS" ] || return 0
  awk -F, 'NR == 1 { for (i = 1; i <= NF; i++) { gsub(/[\r \t]/, "", $i); if ($i == "env") c = i }; next }
    /^#/ { next } { gsub(/[\r \t]/, "", $c); if ($c != "") print $c }' "$ACCOUNTS" |
    while read -r e; do if [ -d "config/$e" ]; then echo "$e"; fi; done
}

changed_files() {
  local base="${CI_MERGE_REQUEST_DIFF_BASE_SHA:-}"
  if [ -z "$base" ] || ! git cat-file -e "$base^{commit}" 2>/dev/null; then
    git fetch -q --depth 200 origin "${CI_MERGE_REQUEST_TARGET_BRANCH_NAME:-$CI_DEFAULT_BRANCH}" || true
    base=$(git merge-base FETCH_HEAD HEAD 2>/dev/null || echo "")
  fi
  [ -n "$base" ] || { echo "__ALL__"; return; }
  git diff --name-only "$base" HEAD
}

# MR: 바뀐 단계. 공용 코드(deployment·ci·policies·tests·versions)가 바뀌면 모든 단계
changed_stages() {
  local files; files=$(changed_files)
  if echo "$files" | grep -qE '^(__ALL__|deployment/|ci/|policies/|tests/|\.gitlab-ci\.yml)'; then all_stages; return; fi
  { echo "$files" | grep -oE '^[0-9]{2}-[a-z0-9-]+/' | tr -d /
    echo "$files" | sed -nE 's|^config/[^/]+/([0-9]{2}-[a-z0-9-]+)\.tfvars$|\1|p'
  } | sort -u | while read -r s; do if [ -f "$s/versions.tf" ]; then echo "$s"; fi; done
}

# MR: 환경 설정이 바뀐 환경 → 그 환경의 모든 단계
#   accounts.csv(계정·역할·state 버킷)가 바뀌면 모든 환경, config/<env>/policy.json이 바뀌면 그 환경
#   config/example/policy.json이 바뀌면 자기 policy.json이 없는 환경(이 파일을 대신 씀) 모두
changed_envs() {
  local files e; files=$(changed_files)
  for e in $(envs); do
    if echo "$files" | grep -qxE "($ACCOUNTS|config/$e/policy\.json)" ||
      { [ ! -f "config/$e/policy.json" ] && echo "$files" | grep -qx "config/example/policy.json"; }; then
      echo "$e"
    fi
  done
}

# plan 대상: "환경 단계" 줄
targets() {
  if [ "${CI_PIPELINE_SOURCE:-}" = merge_request_event ]; then
    local st ce ss e; st=$(changed_stages); ce=$(changed_envs)
    for e in $(envs); do
      ss=$st
      if echo "$ce" | grep -qx "$e"; then ss=$(all_stages); fi
      for s in $ss; do if [ -f "config/$e/$s.tfvars" ]; then echo "$e $s"; fi; done
    done
  else
    echo " $ENVS_ALLOWED " | grep -q " ${ENV:-x} " || die "ENV를 고르세요 ($ENVS_ALLOWED)"
    account_row "$ENV" >/dev/null
    [ -f "${STAGE:-x}/versions.tf" ] || die "STAGE를 고르세요 (00-bootstrap ~ 07-eks-app)"
    [ -f "config/$ENV/$STAGE.tfvars" ] || die "config/$ENV/$STAGE.tfvars 없음"
    echo "$ENV $STAGE"
  fi
}

############################################################
# 환경 계정
############################################################
# <env> <단계>: accounts.csv 줄로 대상 계정 역할 assume → 계정 ID·00-bootstrap naming.env 확인 (부른 subshell 안에서만 유효)
use_env() {
  local acct region role bucket auto c caller part actual naming acct_env
  local row; row=$(account_row "$1") || exit 1
  read -r acct region role bucket auto <<<"$row"
  [[ "$acct" =~ ^[0-9]{12}$ ]] || die "$ACCOUNTS env=$1 account_id가 12자리 숫자가 아님"
  [ "$bucket" != - ] || die "$ACCOUNTS env=$1 state_bucket 없음"
  export TF_STATE_BUCKET="$bucket"
  export AWS_REGION="${region/#-/ap-northeast-2}"
  if [ "$role" != - ]; then # 비우면 Runner 역할 그대로 (같은 계정)
    caller=$(aws sts get-caller-identity --query Arn --output text) || die "Runner 자격 증명 없음"
    part=$(echo "$caller" | cut -d: -f2)
    c=$(aws sts assume-role --role-arn "arn:$part:iam::$acct:role/$role" --role-session-name "gitlab-${CI_PIPELINE_ID:-local}-${CI_JOB_ID:-0}" \
      --query 'Credentials.[AccessKeyId,SecretAccessKey,SessionToken]' --output text) || die "역할 assume 실패: arn:$part:iam::$acct:role/$role"
    read -r AWS_ACCESS_KEY_ID AWS_SECRET_ACCESS_KEY AWS_SESSION_TOKEN <<<"$c"
    export AWS_ACCESS_KEY_ID AWS_SECRET_ACCESS_KEY AWS_SESSION_TOKEN
  fi
  # 1) 실제 계정 = accounts.csv 계정 (역할 이름·계정 ID 잘못 적은 것 막음)
  actual=$(aws sts get-caller-identity --query Account --output text)
  [ "$actual" = "$acct" ] || die "env=$1: 실행 계정 $actual ≠ $ACCOUNTS 계정 $acct"
  # 2) 계정에 기록된 환경(00-bootstrap naming.env, 처음 배포 때 코드가 기록) = ENV (운영 계정에 개발 설정 등을 막음)
  if [ "$2" != 00-bootstrap ]; then
    naming=$(aws ssm get-parameter --name /iac/_account/00-bootstrap/naming --query Parameter.Value --output text 2>/dev/null) ||
      die "env=$1: 계정 $acct에 00-bootstrap naming이 없음 (00-bootstrap을 먼저 배포)"
    acct_env=$(echo "$naming" | sed -n 's/.*"env" *: *"\([^"]*\)".*/\1/p')
    [ "$acct_env" = "$1" ] || die "env=$1: 계정 $acct의 00-bootstrap naming.env는 '$acct_env' (ENV와 다름)"
  fi
  log "환경 $1 계정 $actual ($([ "$2" = 00-bootstrap ] && echo "00-bootstrap: naming.env는 terraform이 ENV와 비교" || echo "naming.env 확인"))"
}

tf_init() { # <환경> <단계>  (단계 폴더 안에서)
  # 단계 폴더의 terraform.tfvars는 예시 값 → 자동으로 읽히지 않게 지우고 config/<환경>/<단계>.tfvars만 씀
  rm -f terraform.tfvars
  # provider는 커밋한 .terraform.lock.hcl의 버전·해시와 같아야 함 (readonly: 다르거나 없으면 멈춤, 잠금 파일을 고치지 않음)
  terraform init -input=false -reconfigure -lockfile=readonly \
    -backend-config="bucket=$TF_STATE_BUCKET" \
    -backend-config="key=$1/$2/terraform.tfstate" \
    -backend-config="region=$AWS_REGION" \
    -backend-config="encrypt=true" \
    -backend-config="use_lockfile=true" >/dev/null
}

############################################################
# 명령
############################################################
cmd_check() {
  setup_terraform
  checkout_module
  local stages
  if [ "${CI_PIPELINE_SOURCE:-}" = merge_request_event ]; then
    stages=$(changed_stages)
  else
    [ -f "${STAGE:-x}/versions.tf" ] || die "STAGE를 고르세요 (00-bootstrap ~ 07-eks-app)"
    stages=$STAGE
  fi
  [ -n "$stages" ] || { log "바뀐 단계 없음"; return 0; }
  log "fmt"
  terraform fmt -check -recursive -diff deployment tests $stages
  for s in $stages; do
    log "$s validate·test"
    (cd "$s" && terraform init -input=false -backend=false -lockfile=readonly >/dev/null && terraform validate -no-color && \
      { if [ -d tests ]; then terraform test -no-color; fi; }) # 테스트 실패 = job 실패 (전에는 || true로 가려졌음)
  done
  # 공용 코드가 바뀌면 repo 전체 조합 테스트(tests/)도
  if [ "${CI_PIPELINE_SOURCE:-}" = merge_request_event ] && changed_files | grep -qE '^(__ALL__|deployment/|tests/)'; then
    log "tests (repo 전체 조합)"
    (cd tests && terraform init -input=false -backend=false -lockfile=readonly >/dev/null && terraform test -no-color)
  fi
}

cmd_plan() {
  setup_terraform
  checkout_module
  local t; t=$(targets)
  [ -n "$t" ] || { log "plan 대상 없음 (바뀐 단계에 config/<환경>/<단계>.tfvars가 없음)"; mkdir -p "$PLANS"; return 0; }
  local destroy=""
  [ "${ACTION:-plan}" = destroy ] && [ "${CI_PIPELINE_SOURCE:-}" != merge_request_event ] && destroy="-destroy"
  echo "$t" | while read -r env stage; do
    (
      use_env "$env" "$stage"
      out="$PLANS/$env/$stage"; mkdir -p "$out"
      cd "$stage"
      log "$env / $stage plan ${destroy}"
      tf_init "$env" "$stage"
      # environment는 ENV 값으로 (tfvars 값보다 우선) → Environment 태그, CSV 환경별 파일(<이름>.<env>.csv)
      terraform plan -input=false -lock-timeout=5m $destroy -var-file="$ROOT/config/$env/$stage.tfvars" -var "environment=$env" \
        -out="$out/tfplan" -no-color | tee "$out/plan.txt"
      terraform show -json "$out/tfplan" > "$out/tfplan.json"
      cp .terraform.lock.hcl "$out/"
      echo "$env $stage ${destroy:+destroy}" > "$out/target"
    )
  done
}

cmd_policy() {
  setup_conftest
  local n=0
  for j in $(find "$PLANS" -name tfplan.json 2>/dev/null); do
    env=$(basename "$(dirname "$(dirname "$j")")")
    data="config/$env/policy.json"; [ -f "$data" ] || data="config/example/policy.json"
    log "$(dirname "${j#$PLANS/}") (정책 값: $data)"
    conftest test --no-color -p policies --data "$data" "$j"
    n=$((n+1))
  done
  log "plan $n개 검사"
}

cmd_security() {
  setup_trivy
  [ -n "$(find "$PLANS" -name tfplan.json 2>/dev/null)" ] || { log "검사할 plan 없음"; return 0; }
  # 폐쇄망: 검사 규칙은 trivy 안에 든 것만 씀 (--skip-check-update). 예외는 .trivyignore
  trivy config --quiet --skip-check-update --severity "${TRIVY_SEVERITY:-CRITICAL}" --exit-code 1 \
    --ignorefile .trivyignore --cache-dir "$ROOT/.ci-trivy" "$PLANS"
}

cmd_apply() {
  [ "${CI_PIPELINE_SOURCE:-}" = web ] || die "apply는 웹 실행에서만"
  [ "${CI_COMMIT_BRANCH:-}" = "${CI_DEFAULT_BRANCH:-}" ] || die "apply는 기본 브랜치에서만"
  setup_terraform
  checkout_module
  local f; f=$(find "$PLANS" -name target | head -2)
  [ "$(echo "$f" | grep -c .)" = 1 ] || die "apply는 plan 하나만 (환경·단계 하나)"
  read -r env stage mode < "$f"
  [ "$env" = "$ENV" ] && [ "$stage" = "$STAGE" ] || die "plan 대상($env/$stage)과 입력($ENV/$STAGE)이 다름"
  # 자동 모드는 환경이 허용해야만 (accounts.csv auto_apply=true. 운영은 false → 실수로 auto를 골라도 여기서 멈춤)
  local apply_mode="${APPLY_MODE:-manual}" auto
  case "$apply_mode" in manual|auto) ;; *) die "APPLY_MODE는 manual 또는 auto: $apply_mode" ;; esac
  if [ "$apply_mode" = auto ]; then
    auto=$(account_row "$env" | awk '{print $5}')
    [ "$auto" = true ] ||
      die "환경 $env는 자동 apply를 허용하지 않음 ($ACCOUNTS auto_apply=true 필요). APPLY_MODE=manual로 다시 실행하세요"
  fi
  (
    use_env "$env" "$stage"
    out="$PLANS/$env/$stage"
    cd "$stage"
    cp "$out/.terraform.lock.hcl" .
    tf_init "$env" "$stage"
    log "$env / $stage apply ${mode} (검사를 통과한 plan 그대로, APPLY_MODE=$apply_mode)"
    terraform apply -input=false -lock-timeout=5m -no-color "$out/tfplan"
  )
}

case "${1:-}" in
  check|plan|policy|security|apply) "cmd_$1" ;;
  *) sed -n '2,12p' "$0"; exit 1 ;;
esac
