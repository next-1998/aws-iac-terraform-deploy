#!/bin/bash
# SSH 포트 설정 (03-compute ssh_port). user_data로 서버를 처음 만들 때 한 번만 실행됩니다.
#   이후 포트 변경은 서버에서 직접 합니다 (Terraform은 user_data 변경을 기존 서버에 적용하지 않음)
#   SG 규칙은 CSV 포트 칸의 ssh가 같은 값을 씁니다
PORT=${ssh_port}

if [ "$PORT" != "22" ]; then
  # sshd 설정: Include sshd_config.d가 있으면 drop-in, 없으면 sshd_config에 직접
  if [ -d /etc/ssh/sshd_config.d ] && grep -qiE '^Include /etc/ssh/sshd_config.d' /etc/ssh/sshd_config; then
    echo "Port $PORT" > /etc/ssh/sshd_config.d/00-iac-port.conf
  else
    sed -i -E 's/^#?Port .*/Port '"$PORT"'/' /etc/ssh/sshd_config
    grep -qE "^Port $PORT" /etc/ssh/sshd_config || echo "Port $PORT" >> /etc/ssh/sshd_config
  fi

  # SELinux가 켜져 있으면 새 포트를 SSH 포트로 허용 (RHEL 계열)
  if command -v getenforce >/dev/null 2>&1 && [ "$(getenforce)" != "Disabled" ]; then
    command -v semanage >/dev/null 2>&1 || dnf -y install policycoreutils-python-utils >/dev/null 2>&1 || yum -y install policycoreutils-python-utils >/dev/null 2>&1
    semanage port -a -t ssh_port_t -p tcp "$PORT" 2>/dev/null || semanage port -m -t ssh_port_t -p tcp "$PORT"
  fi

  # Ubuntu 22.10 이후는 ssh.socket이 포트를 정함 → socket 재시작
  if systemctl is-enabled ssh.socket >/dev/null 2>&1; then
    systemctl daemon-reload
    systemctl restart ssh.socket
  fi
  systemctl restart sshd 2>/dev/null || systemctl restart ssh
fi
