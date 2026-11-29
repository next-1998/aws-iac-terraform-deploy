#!/bin/bash
# EKS 관리 도구 설치: 00-bootstrap 도구 버킷에서 받아 sha256을 확인하고 /usr/local/bin에 설치
#   SSM 연결(AWS-RunShellScript, root)이 실행. 여러 번 실행해도 결과가 같음
#   BUCKET, REGION, TOOLS는 Terraform이 이 스크립트 앞에 넣음. TOOLS는 한 줄에 도구 하나:
#     <도구>|<버전>|<sha256>      예) kubectl|1.33.4|<64자리>
#   버킷 경로: s3://<BUCKET>/<도구>/<버전>/linux-<amd64|arm64>/<도구>
#   도구마다
#     1) 이미 같은 버전이 PATH에 있으면 건너뜀 (고객 보안 이미지에 포함된 경우 등)
#     2) 내려받기 (S3 gateway endpoint, 인터넷 불필요) → sha256 확인 (다르면 설치하지 않음)
#     3) /usr/local/bin/<도구>로 설치 (0755)
#   한 도구가 실패해도 나머지는 계속 처리하고, 마지막에 실패로 끝냄 (SSM 연결 상태 Failed)
set -uo pipefail
: "${BUCKET:?BUCKET이 없습니다}"
: "${REGION:?REGION이 없습니다}"
: "${TOOLS:?TOOLS가 없습니다}"

case "$(uname -m)" in
  x86_64) ARCH=amd64 ;;
  aarch64) ARCH=arm64 ;;
  *) echo "지원하지 않는 아키텍처: $(uname -m)"; exit 1 ;;
esac
command -v aws >/dev/null 2>&1 || { echo "[오류] AWS CLI가 없습니다 (이미지에 AWS CLI v2 필요)"; exit 1; }
echo "ARCH=linux-${ARCH} BUCKET=${BUCKET}"

FAILED=0
fail() { echo "[오류] $*"; FAILED=1; }

# 설치된 버전 (앞의 v 제외). 없으면 빈 값
current_version() {
  case "$1" in
    kubectl) kubectl version --client 2>/dev/null | grep -o 'v[0-9][0-9.]*' | head -1 | sed 's/^v//' ;;
    helm) helm version --template '{{.Version}}' 2>/dev/null | sed 's/^v//' ;;
  esac
}

WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT
export PATH="/usr/local/bin:${PATH}"

while IFS='|' read -r NAME VER SHA; do
  [ -z "${NAME}" ] && continue
  CUR=$(current_version "${NAME}")
  if [ "${CUR}" = "${VER}" ]; then
    echo "${NAME} ${VER}: 이미 설치됨 ($(command -v "${NAME}"))"
    continue
  fi
  SRC="s3://${BUCKET}/${NAME}/${VER}/linux-${ARCH}/${NAME}"
  echo "${NAME}: ${CUR:-없음} → ${VER} (${SRC})"
  if ! aws s3 cp --region "${REGION}" --only-show-errors "${SRC}" "${WORK}/${NAME}"; then
    fail "${NAME}: 내려받기 실패. 도구 버킷에 ${NAME}/${VER}/linux-${ARCH}/${NAME} 파일이 있는지 확인하세요"
    continue
  fi
  GOT=$(sha256sum "${WORK}/${NAME}" | awk '{print $1}')
  if [ "${GOT}" != "${SHA}" ]; then
    fail "${NAME}: sha256 불일치 (기대 ${SHA}, 실제 ${GOT}). 올린 파일 또는 tfvars의 sha256을 확인하세요 (linux-${ARCH}용)"
    continue
  fi
  install -m 0755 "${WORK}/${NAME}" "/usr/local/bin/${NAME}" || { fail "${NAME}: 설치 실패"; continue; }
  NEW=$(current_version "${NAME}")
  [ "${NEW}" = "${VER}" ] || { fail "${NAME}: 설치 후 버전이 다름 (${NEW:-확인 불가})"; continue; }
  echo "${NAME} ${VER}: 설치 완료 (/usr/local/bin/${NAME})"
done <<< "${TOOLS}"

exit "${FAILED}"
