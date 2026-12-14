#!/bin/bash
# 파이프라인 도구 받기·확인·도구 버킷에 올리기 (구축 담당자, 인터넷 되는 PC/서버에서)
#   Runner는 폐쇄망이라 인터넷에서 받지 못함 → 받아서 반입한 뒤 도구 버킷에 올림 (job이 S3에서 받음)
#
#   사용법 (repo 루트에서, module repo가 옆 폴더 ../aws-iac-terraform-module 에 있어야 함)
#     ci/prepare_tools.sh download                # 받기 + 공식 sha256 확인 (인터넷 PC, terraform 필요)
#     ci/prepare_tools.sh upload <도구 버킷>       # 올리기 + sha256 출력 (AWS 자격 증명 필요)
#
#   받는 것 (버전은 ci/versions.env)
#     terraform          linux amd64 zip         (releases.hashicorp.com, SHA256SUMS로 확인)
#     terraform provider 모든 단계가 쓰는 provider (terraform providers mirror, linux_amd64)
#     conftest           정책 검사               (GitHub release, checksums.txt로 확인)
#     trivy              보안 검사               (GitHub release, checksums.txt로 확인)
#
#   올리는 위치 (도구 버킷 규칙 <도구>/<버전>/<OS>-<아키텍처>/<파일>)
#     s3://<버킷>/terraform/<버전>/linux-amd64/terraform.zip
#     s3://<버킷>/conftest/<버전>/linux-amd64/conftest.tar.gz
#     s3://<버킷>/trivy/<버전>/linux-amd64/trivy.tar.gz
#     s3://<버킷>/terraform-providers/registry.terraform.io/<namespace>/<type>/terraform-provider-<type>_<버전>_linux_amd64.zip
#   upload가 출력하는 sha256을 ci/versions.env에 넣습니다.
set -euo pipefail

ROOT=$(cd "$(dirname "$0")/.." && pwd)
. "$ROOT/ci/versions.env"
OUT="$ROOT/.ci-tools"

usage() { sed -n '2,22p' "$0"; exit 1; }
[ $# -ge 1 ] || usage

check_sum() { # <파일> <체크섬 목록> <목록 안 이름>
  local want got
  want=$(awk -v n="$3" '$2 == n || $2 == "*"n {print $1}' "$2")
  [ -n "$want" ] || { echo "[오류] 체크섬 목록에 $3 없음"; exit 1; }
  got=$(sha256sum "$1" | awk '{print $1}')
  [ "$want" = "$got" ] || { echo "[오류] sha256 불일치: $3"; exit 1; }
  echo "  확인: $3"
}

case "$1" in
  download)
    command -v terraform >/dev/null || { echo "[오류] terraform 필요 (provider mirror)"; exit 1; }
    [ -d "$ROOT/../aws-iac-terraform-module" ] || { echo "[오류] module repo가 ../aws-iac-terraform-module 에 없음"; exit 1; }
    rm -rf "$OUT" && mkdir -p "$OUT/providers"
    cd "$OUT"

    echo "== terraform $TERRAFORM_VERSION"
    base="https://releases.hashicorp.com/terraform/$TERRAFORM_VERSION"
    curl -fsSLO "$base/terraform_${TERRAFORM_VERSION}_linux_amd64.zip"
    curl -fsSLO "$base/terraform_${TERRAFORM_VERSION}_SHA256SUMS"
    check_sum "terraform_${TERRAFORM_VERSION}_linux_amd64.zip" "terraform_${TERRAFORM_VERSION}_SHA256SUMS" "terraform_${TERRAFORM_VERSION}_linux_amd64.zip"
    mv "terraform_${TERRAFORM_VERSION}_linux_amd64.zip" terraform.zip

    echo "== conftest $CONFTEST_VERSION"
    base="https://github.com/open-policy-agent/conftest/releases/download/v$CONFTEST_VERSION"
    curl -fsSLO "$base/conftest_${CONFTEST_VERSION}_Linux_x86_64.tar.gz"
    curl -fsSL -o conftest_checksums.txt "$base/checksums.txt"
    check_sum "conftest_${CONFTEST_VERSION}_Linux_x86_64.tar.gz" conftest_checksums.txt "conftest_${CONFTEST_VERSION}_Linux_x86_64.tar.gz"
    mv "conftest_${CONFTEST_VERSION}_Linux_x86_64.tar.gz" conftest.tar.gz

    echo "== trivy $TRIVY_VERSION"
    base="https://github.com/aquasecurity/trivy/releases/download/v$TRIVY_VERSION"
    curl -fsSLO "$base/trivy_${TRIVY_VERSION}_Linux-64bit.tar.gz"
    curl -fsSLO "$base/trivy_${TRIVY_VERSION}_checksums.txt"
    check_sum "trivy_${TRIVY_VERSION}_Linux-64bit.tar.gz" "trivy_${TRIVY_VERSION}_checksums.txt" "trivy_${TRIVY_VERSION}_Linux-64bit.tar.gz"
    mv "trivy_${TRIVY_VERSION}_Linux-64bit.tar.gz" trivy.tar.gz
    # 서명까지 확인하려면: cosign verify-blob (trivy_<버전>_checksums.txt.sigstore.json) — README 참고

    echo "== terraform provider (모든 단계, linux_amd64)"
    for d in "$ROOT"/[0-9][0-9]-*/ "$ROOT"/tests/; do
      compgen -G "$d*.tf" >/dev/null || continue # 단계는 versions.tf, tests/는 main.tf에 required_providers
      echo "  $(basename "$d")"
      # 커밋한 .terraform.lock.hcl의 버전을 받음 (CI init -lockfile=readonly가 해시를 확인). tests/도 CI가 init함
      # mirror는 모듈 안 provider까지 보려면 모듈이 받아져 있어야 함 → get(모듈만, provider·backend 안 받음)
      (cd "$d" && terraform get >/dev/null && terraform providers mirror -platform=linux_amd64 "$OUT/providers" >/dev/null)
    done
    find "$OUT/providers" -name '*.zip' | sed "s|$OUT/providers/|  |"
    echo "받기 완료: $OUT (이 폴더를 반입한 뒤 upload)"
    ;;
  upload)
    [ $# -ge 2 ] || usage
    B=$2
    [ -f "$OUT/terraform.zip" ] || { echo "[오류] $OUT 에 받은 파일이 없음 (download 먼저)"; exit 1; }
    aws s3 cp --only-show-errors "$OUT/terraform.zip" "s3://$B/terraform/$TERRAFORM_VERSION/linux-amd64/terraform.zip"
    aws s3 cp --only-show-errors "$OUT/conftest.tar.gz" "s3://$B/conftest/$CONFTEST_VERSION/linux-amd64/conftest.tar.gz"
    aws s3 cp --only-show-errors "$OUT/trivy.tar.gz" "s3://$B/trivy/$TRIVY_VERSION/linux-amd64/trivy.tar.gz"
    # provider: zip만 올림 (json 색인은 filesystem mirror에 필요 없음)
    aws s3 sync --only-show-errors "$OUT/providers/" "s3://$B/terraform-providers/" --exclude '*' --include '*.zip'
    echo "올리기 완료. ci/versions.env에 넣을 값:"
    echo "TERRAFORM_SHA256=$(sha256sum "$OUT/terraform.zip" | awk '{print $1}')"
    echo "CONFTEST_SHA256=$(sha256sum "$OUT/conftest.tar.gz" | awk '{print $1}')"
    echo "TRIVY_SHA256=$(sha256sum "$OUT/trivy.tar.gz" | awk '{print $1}')"
    ;;
  *) usage ;;
esac
