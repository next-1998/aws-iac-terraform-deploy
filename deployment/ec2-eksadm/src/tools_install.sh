#!/bin/bash
# 운영 도구 설치: OS 패키지(git 등) + SSM Agent가 받아 둔 파일(aws:downloadContent)의 sha256을 확인하고 설치
#   SSM 문서(<np>-ssd-eksadmtools-01)의 runShellScript 단계(root)가 실행. 여러 번 실행해도 결과가 같음
#   PACKAGES, TOOLS, DOCKER_DATA_ROOT는 Terraform이 이 스크립트 앞에 넣음
#     PACKAGES : OS 패키지 이름 (공백 구분, 예: git). 없으면 dnf/yum/apt로 설치, 있으면 건너뜀
#     TOOLS    : 한 줄에 도구 하나 <도구>|<버전>|<sha256>|<받은 위치>|<파일 이름>
#   도구마다
#     1) 이미 같은 버전이 있으면 건너뜀 (고객 보안 이미지에 포함된 경우 등. 이때는 sha256을 보지 않음)
#     2) 받은 파일 sha256 확인 (다르면 설치하지 않음)
#     3) 설치
#        kubectl, helm, k9s : /usr/local/bin/<도구> (0755)
#        docker             : iptables가 없으면 OS 패키지로 설치 → tgz 안의 실행 파일 → /usr/local/bin,
#                             systemd docker.service 등록·시작, 데몬 보안 설정, 일반 사용자 docker 그룹. 시작에 실패하면 서비스를 꺼 둠
#                             (같은 버전이 있어도 설정은 매번 맞춤)
#        awscli             : zip → aws/install (/usr/local/aws-cli, /usr/local/bin/aws)
#   OS 패키지: AL2023은 OS 저장소가 S3에 있어 폐쇄망에서도 S3 gateway endpoint로 설치됨. 다른 OS는 고객 내부 저장소 필요
#   한 도구가 실패해도 나머지는 계속 처리하고, 마지막에 실패로 끝냄 (SSM 연결 상태 Failed)
set -uo pipefail
TOOLS="${TOOLS:-}"
PACKAGES="${PACKAGES:-}"
DOCKER_DATA_ROOT="${DOCKER_DATA_ROOT:-}"
export PATH="/usr/local/bin:${PATH}"

FAILED=0
fail() { echo "[오류] $*"; FAILED=1; }

# OS 패키지 관리자
. /etc/os-release
case " ${ID} ${ID_LIKE:-} " in
  *" debian "*|*" ubuntu "*) PKG_FAMILY=debian ;;
  *" rhel "*|*" fedora "*|*" centos "*|*" amzn "*) PKG_FAMILY=rhel ;;
  *) PKG_FAMILY=unknown ;;
esac
pkg_installed() {
  case "${PKG_FAMILY}" in
    rhel) rpm -q "$1" >/dev/null 2>&1 ;;
    debian) dpkg -s "$1" >/dev/null 2>&1 ;;
    *) return 1 ;;
  esac
}
pkg_install() {
  case "${PKG_FAMILY}" in
    rhel) if command -v dnf >/dev/null 2>&1; then dnf install -y -q "$@"; else yum install -y -q "$@"; fi ;;
    debian) DEBIAN_FRONTEND=noninteractive apt-get update -qq && DEBIAN_FRONTEND=noninteractive apt-get install -y -qq "$@" ;;
    *) echo "지원하지 않는 OS: ${ID}"; return 1 ;;
  esac
}

for P in ${PACKAGES}; do
  if pkg_installed "${P}"; then
    echo "${P} (OS 패키지): 이미 설치됨"
  elif pkg_install "${P}"; then
    echo "${P} (OS 패키지): 설치 완료"
  else
    fail "${P} (OS 패키지): 설치 실패. OS 저장소에 접근할 수 있어야 합니다 (AL2023: S3 gateway endpoint, 그 밖의 OS: 고객 내부 저장소)"
  fi
done

# 설치된 버전 (앞의 v 제외). 없으면 빈 값
current_version() {
  case "$1" in
    kubectl) kubectl version --client 2>/dev/null | grep -o 'v[0-9][0-9.]*' | head -1 | sed 's/^v//' ;;
    helm) helm version --short 2>/dev/null | grep -o 'v[0-9][0-9.]*' | head -1 | sed 's/^v//' ;;
    k9s) k9s version -s 2>/dev/null | grep -i '^version' | grep -o 'v\?[0-9][0-9.]*' | head -1 | sed 's/^v//' ;;
    docker) dockerd --version 2>/dev/null | grep -o '[0-9][0-9.]*' | head -1 ;;
    awscli) aws --version 2>/dev/null | grep -o 'aws-cli/[0-9][0-9.]*' | sed 's#aws-cli/##' ;;
  esac
}

# 받은 파일 경로 (downloadContent는 받은 위치 아래에 원래 파일 이름으로 저장)
downloaded_file() {
  local dest="$1" file="$2"
  if [ -f "${dest}/${file}" ]; then echo "${dest}/${file}"
  elif [ -f "${dest}" ]; then echo "${dest}"
  else find "${dest}" -type f -name "${file}" 2>/dev/null | head -1
  fi
}

install_docker() {
  local tgz="$1" work
  # dockerd는 컨테이너 네트워크(bridge NAT)에 iptables가 필요 (정적 바이너리에 없음, AL2023 기본 이미지에도 없음)
  if ! command -v iptables >/dev/null 2>&1; then
    local ipt=iptables-nft
    [ "${PKG_FAMILY}" = debian ] && ipt=iptables
    echo "docker: iptables 없음 → OS 패키지 ${ipt} 설치"
    pkg_install "${ipt}" || { echo "iptables 설치 실패. OS 저장소 접근이 필요하거나, 이미지에 iptables를 넣어야 합니다"; return 1; }
  fi
  work=$(mktemp -d)
  tar xzf "${tgz}" -C "${work}" || { rm -rf "${work}"; return 1; }
  [ -d "${work}/docker" ] || { echo "tgz 안에 docker/ 폴더가 없습니다"; rm -rf "${work}"; return 1; }
  systemctl stop docker.socket docker.service >/dev/null 2>&1 || true
  install -m 0755 "${work}"/docker/* /usr/local/bin/ || { rm -rf "${work}"; return 1; }
  rm -rf "${work}"
  configure_docker restart
}

# docker 설정 (설치할 때와, 이미 같은 버전이 있을 때도 매번 실행 → 코드의 설정이 항상 서버에 반영됨)
#   systemd 서비스, 데몬 기본 보안 설정, docker 그룹·사용자. 설정이 바뀌었거나 서비스가 꺼져 있으면 재시작
configure_docker() {
  local mode="${1:-}" before after
  before=$(cat /etc/systemd/system/docker.socket /etc/systemd/system/docker.service /etc/docker/daemon.json 2>/dev/null | sha256sum)
  getent group docker >/dev/null || groupadd --system docker

  # systemd 서비스 (/etc/systemd/system: OS 패키지 서비스보다 우선). 정적 바이너리라 dockerd가 containerd를 직접 띄움
  cat > /etc/systemd/system/docker.socket <<'UNIT'
[Unit]
Description=Docker Socket for the API

[Socket]
ListenStream=/run/docker.sock
SocketMode=0660
SocketUser=root
SocketGroup=docker

[Install]
WantedBy=sockets.target
UNIT
  cat > /etc/systemd/system/docker.service <<'UNIT'
[Unit]
Description=Docker Application Container Engine (static binaries, installed by IaC)
After=network-online.target docker.socket
Wants=network-online.target
Requires=docker.socket

[Service]
Type=notify
ExecStart=/usr/local/bin/dockerd -H fd://
ExecReload=/bin/kill -s HUP $MAINPID
Restart=always
RestartSec=2
LimitNOFILE=infinity
LimitNPROC=infinity
TasksMax=infinity
Delegate=yes
KillMode=process

[Install]
WantedBy=multi-user.target
UNIT

  # 데몬 기본 보안 설정 (항상 적용. daemon.json에 다른 설정이 있으면 유지하고 아래 값만 맞춤)
  #   no-new-privileges : 컨테이너 안에서 권한 상승(setuid 등) 차단
  #   log-opts          : 컨테이너 로그 순환 (10MB x 3개, 디스크 가득 참 방지)
  #   live-restore      : 데몬 재시작·업그레이드 때 실행 중인 컨테이너 유지
  #   hosts 제거        : 원격 API(TCP 2375/2376) 금지. 유닉스 소켓(/run/docker.sock, docker 그룹)만
  #   data-root         : docker_data_root를 준 경우만
  mkdir -p /etc/docker
  [ -n "${DOCKER_DATA_ROOT}" ] && mkdir -p "${DOCKER_DATA_ROOT}"
  if command -v python3 >/dev/null 2>&1; then
    python3 - "${DOCKER_DATA_ROOT}" <<'PY' || return 1
import json, os, sys
p = "/etc/docker/daemon.json"
d = {}
if os.path.exists(p) and os.path.getsize(p) > 0:
    d = json.load(open(p))
d.pop("hosts", None)
d["no-new-privileges"] = True
d["log-driver"] = "json-file"
d["log-opts"] = {"max-size": "10m", "max-file": "3"}
d["live-restore"] = True
if sys.argv[1]:
    d["data-root"] = sys.argv[1]
else:
    d.pop("data-root", None)
json.dump(d, open(p, "w"), indent=2)
PY
  else
    {
      echo '{'
      [ -n "${DOCKER_DATA_ROOT}" ] && echo "  \"data-root\": \"${DOCKER_DATA_ROOT}\","
      echo '  "no-new-privileges": true,'
      echo '  "log-driver": "json-file",'
      echo '  "log-opts": { "max-size": "10m", "max-file": "3" },'
      echo '  "live-restore": true'
      echo '}'
    } > /etc/docker/daemon.json
  fi

  # 일반 사용자 모두 docker 사용 (docker 그룹 = 사실상 root 권한. 서버 접근은 접근자 SG로 관리자·프로젝트 수행원만)
  #   일반 사용자 = UID 1000 이상 + 로그인 셸 (ec2-user, ssm-user, 담당자가 만든 계정)
  #   ssm-user처럼 나중에 생기는 계정은 타이머(5분)가 그룹에 넣음 → 다음 접속부터 사용
  cat > /usr/local/sbin/docker-group-sync <<'SYNC'
#!/bin/bash
# 일반 사용자(UID 1000 이상, 로그인 셸)를 docker 그룹에 넣음 (IaC가 설치, docker-group-sync.timer가 5분마다 실행)
getent passwd | awk -F: '$3 >= 1000 && $3 < 60000 && $7 !~ /(nologin|false)$/ { print $1 }' | while read -r u; do
  id -nG "$u" | tr ' ' '\n' | grep -qx docker || { usermod -aG docker "$u" && echo "docker 그룹에 추가: $u"; }
done
SYNC
  chmod 0755 /usr/local/sbin/docker-group-sync
  cat > /etc/systemd/system/docker-group-sync.service <<'UNIT'
[Unit]
Description=Add regular users to the docker group (installed by IaC)

[Service]
Type=oneshot
ExecStart=/usr/local/sbin/docker-group-sync
UNIT
  cat > /etc/systemd/system/docker-group-sync.timer <<'UNIT'
[Unit]
Description=Add regular users to the docker group every 5 minutes (installed by IaC)

[Timer]
OnBootSec=1min
OnUnitActiveSec=5min

[Install]
WantedBy=timers.target
UNIT

  systemctl daemon-reload
  systemctl enable docker.socket docker.service >/dev/null 2>&1
  systemctl enable --now docker-group-sync.timer >/dev/null 2>&1
  /usr/local/sbin/docker-group-sync

  after=$(cat /etc/systemd/system/docker.socket /etc/systemd/system/docker.service /etc/docker/daemon.json 2>/dev/null | sha256sum)
  if [ "${mode}" != restart ] && [ "${before}" = "${after}" ] && systemctl is-active --quiet docker.service; then
    echo "docker 설정: 변경 없음"
    return 0
  fi
  echo "docker 설정: 적용 (재시작)"
  if ! systemctl restart docker.socket docker.service; then
    journalctl -u docker.service -n 20 --no-pager
    # 실패한 채로 두면 Restart=always로 재시작을 계속 반복함 → 꺼 두고 실패로 끝냄 (원인을 고친 뒤 다시 실행하면 켜짐)
    systemctl disable --now docker.service docker.socket >/dev/null 2>&1
    return 1
  fi
  docker info 2>/dev/null | grep -E 'Server Version|Docker Root Dir' || return 1
}

install_awscli() {
  local zip="$1" work
  work=$(mktemp -d)
  if command -v unzip >/dev/null 2>&1; then
    unzip -q "${zip}" -d "${work}" || { rm -rf "${work}"; return 1; }
  elif command -v python3 >/dev/null 2>&1; then
    python3 -m zipfile -e "${zip}" "${work}" || { rm -rf "${work}"; return 1; }
    chmod -R u+x "${work}/aws" # python zipfile은 실행 권한을 살리지 않음
  else
    echo "zip을 풀 도구(unzip 또는 python3)가 없습니다"; rm -rf "${work}"; return 1
  fi
  "${work}/aws/install" -i /usr/local/aws-cli -b /usr/local/bin --update || { rm -rf "${work}"; return 1; }
  rm -rf "${work}"
}

while IFS='|' read -r NAME VER SHA DEST FILE; do
  [ -z "${NAME}" ] && continue
  CUR=$(current_version "${NAME}")
  if [ "${CUR}" = "${VER}" ]; then
    echo "${NAME} ${VER}: 이미 설치됨"
    # docker는 설치를 건너뛰어도 설정(서비스, 데몬 보안 설정, 사용자)은 매번 맞춤
    if [ "${NAME}" = docker ]; then configure_docker || fail "docker: 설정·시작 실패"; fi
    continue
  fi
  SRC=$(downloaded_file "${DEST}" "${FILE}")
  if [ -z "${SRC}" ]; then
    fail "${NAME}: 받은 파일이 없습니다 (${DEST}/${FILE}). 도구 버킷에 ${NAME}/${VER}/linux-<arch>/${FILE}가 있는지 확인하세요"
    continue
  fi
  GOT=$(sha256sum "${SRC}" | awk '{print $1}')
  if [ "${GOT}" != "${SHA}" ]; then
    fail "${NAME}: sha256 불일치 (기대 ${SHA}, 실제 ${GOT}). 올린 파일 또는 tfvars의 sha256을 확인하세요"
    continue
  fi
  echo "${NAME}: ${CUR:-없음} → ${VER}"
  case "${NAME}" in
    kubectl|helm|k9s) install -m 0755 "${SRC}" "/usr/local/bin/${NAME}" ;;
    docker) install_docker "${SRC}" ;;
    awscli) install_awscli "${SRC}" ;;
    *) false ;;
  esac || { fail "${NAME}: 설치 실패"; continue; }
  NEW=$(current_version "${NAME}")
  [ "${NEW}" = "${VER}" ] || { fail "${NAME}: 설치 후 버전이 다름 (${NEW:-확인 불가})"; continue; }
  echo "${NAME} ${VER}: 설치 완료"
done <<< "${TOOLS}"

# 받은 파일 정리 (설치한 뒤에는 필요 없음)
rm -rf /var/tmp/iac-tools
exit "${FAILED}"
