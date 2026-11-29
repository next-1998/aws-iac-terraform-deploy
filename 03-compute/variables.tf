############################################################
# 03-compute 입력 (사이트마다 구성이 다르므로 사이트에 맞게 추가·삭제합니다)
############################################################

# ── 공통 ──────────────────────────────────────────────────────
# ── ec2-was ───────────────────────────────────────────────────
variable "was" {
  description = "WAS 서버 설정"
  type = object({
    enabled          = optional(bool, true)
    ami              = string
    instance_type    = optional(string, "t3.micro")
    root_volume_size = optional(number, 30)
    root_auto_grow   = optional(object({ max_size = number, threshold = optional(number, 80), increase_percent = optional(number, 20), min_increase = optional(number, 10) })) # 루트 볼륨 자동 증설 (null이면 끔)
    backup_plans     = optional(list(string), [])                                                                                                                              # AWS Backup 플랜 목록 (02-shared, 예: ["daily"]). 고정 서버에 태그 Backup-daily = true
    key_pair_name    = optional(string)                                                                                                                                        # 미리 만든 key pair 이름 (null이면 Session Manager로만 접속)
    project_access   = optional(bool)                                                                                                                                          # 필수 협의값: 프로젝트 수행자(project_adm, project_dev)가 이 서버에 SSH로 접근하는지. 비우면 plan에서 막힘

    ebs_volumes         = optional(list(object({ device_name = string, volume_size = number, volume_type = optional(string, "gp3"), mount_point = optional(string), fs_type = optional(string, "xfs"), mount_options = optional(string, "defaults,nofail"), auto_grow = optional(object({ max_size = number, threshold = optional(number, 80), increase_percent = optional(number, 20), min_increase = optional(number, 10) })) })), [])
    weekend_stop_enable = optional(bool, false)
    enable_alb          = optional(bool, true)
    alb_internal        = optional(bool, true)
    alb_record_name     = optional(string, "web")
    app_port            = optional(number, 8080)
    health_check_path   = optional(string, "/")
    autoscale           = optional(any, {}) # 자동 확장 (deployment/ec2-<용도>/variables.tf의 autoscale, 기본 꺼짐)
  })

  validation {
    condition     = can(regex("^ami-[0-9a-f]{8,17}$", var.was.ami))
    error_message = "was.ami는 AMI ID(ami-로 시작) 형식이어야 합니다. 커스텀 이미지는 이 계정·리전에 공유된 AMI ID를 넣습니다."
  }
}

# ── ec2-webide ────────────────────────────────────────────────
variable "webide" {
  description = "Web IDE 서버 설정"
  type = object({
    enabled          = optional(bool, true)
    ami              = string
    instance_type    = optional(string, "t3.medium")
    root_volume_size = optional(number, 30)
    root_auto_grow   = optional(object({ max_size = number, threshold = optional(number, 80), increase_percent = optional(number, 20), min_increase = optional(number, 10) })) # 루트 볼륨 자동 증설 (null이면 끔)
    backup_plans     = optional(list(string), [])                                                                                                                              # AWS Backup 플랜 목록 (02-shared, 예: ["daily"]). 고정 서버에 태그 Backup-daily = true
    key_pair_name    = optional(string)                                                                                                                                        # 미리 만든 key pair 이름 (null이면 Session Manager로만 접속)
    project_access   = optional(bool)                                                                                                                                          # 필수 협의값: 프로젝트 수행자(project_adm, project_dev)가 이 서버에 SSH로 접근하는지. 비우면 plan에서 막힘

    ebs_volumes         = optional(list(object({ device_name = string, volume_size = number, volume_type = optional(string, "gp3"), mount_point = optional(string), fs_type = optional(string, "xfs"), mount_options = optional(string, "defaults,nofail"), auto_grow = optional(object({ max_size = number, threshold = optional(number, 80), increase_percent = optional(number, 20), min_increase = optional(number, 10) })) })), [])
    weekend_stop_enable = optional(bool, false)
    enable_alb          = optional(bool, false)
    alb_internal        = optional(bool, true)
    alb_record_name     = optional(string, "ide")
    app_port            = optional(number, 80)
    health_check_path   = optional(string, "/")
    autoscale           = optional(any, {}) # 자동 확장 (deployment/ec2-<용도>/variables.tf의 autoscale, 기본 꺼짐)
  })

  validation {
    condition     = can(regex("^ami-[0-9a-f]{8,17}$", var.webide.ami))
    error_message = "webide.ami는 AMI ID(ami-로 시작) 형식이어야 합니다. 커스텀 이미지는 이 계정·리전에 공유된 AMI ID를 넣습니다."
  }
}

# ── ec2-eksadm (EKS 관리 서버, bastion 역할 겸함) ───────────────
variable "eksadm" {
  description = "EKS 관리 서버 (bastion 역할 겸함: 운영 접속, kubectl·docker 등 운영 도구). 04-eks가 이 서버 SG에서만 EKS API(443)를 허용하고 이 서버 역할을 클러스터 관리자로 등록"
  type = object({
    enabled          = optional(bool, false)
    ami              = optional(string)
    instance_type    = optional(string, "t3.small")
    root_volume_size = optional(number, 30)
    root_auto_grow   = optional(object({ max_size = number, threshold = optional(number, 80), increase_percent = optional(number, 20), min_increase = optional(number, 10) })) # 루트 볼륨 자동 증설 (null이면 끔)
    backup_plans     = optional(list(string), [])                                                                                                                              # AWS Backup 플랜 목록 (02-shared)
    key_pair_name    = optional(string)                                                                                                                                        # 미리 만든 key pair 이름 (null이면 Session Manager로만 접속)
    project_access   = optional(bool)                                                                                                                                          # 필수 협의값: 프로젝트 수행자(project_adm, project_dev)가 이 서버에 SSH로 접근하는지. 비우면 plan에서 막힘

    ebs_volumes         = optional(list(object({ device_name = string, volume_size = number, volume_type = optional(string, "gp3"), mount_point = optional(string), fs_type = optional(string, "xfs"), mount_options = optional(string, "defaults,nofail"), auto_grow = optional(object({ max_size = number, threshold = optional(number, 80), increase_percent = optional(number, 20), min_increase = optional(number, 10) })) })), [])
    weekend_stop_enable = optional(bool, false)

    # 설치할 도구 (kubectl, helm, k9s, docker, awscli 중 넣은 것만). 파일은 00-bootstrap 도구 버킷 (deployment/ec2-eksadm/README.md)
    tools            = optional(map(object({ version = string, sha256 = string })), {})
    docker_data_root = optional(string)           # docker 데이터 위치 (null이면 /var/lib/docker)
    packages         = optional(list(string), []) # OS 패키지로 설치할 도구 (git). AL2023은 폐쇄망에서도 OS 저장소(S3) 사용
  })
  default = {}

  validation {
    condition     = !var.eksadm.enabled || can(regex("^ami-[0-9a-f]{8,17}$", var.eksadm.ami))
    error_message = "eksadm.ami는 AMI ID(ami-로 시작) 형식이어야 합니다. 커스텀 이미지는 이 계정·리전에 공유된 AMI ID를 넣습니다."
  }
  validation {
    condition     = alltrue([for k in keys(var.eksadm.tools) : contains(["kubectl", "helm", "k9s", "docker", "awscli"], k)])
    error_message = "eksadm.tools에 쓸 수 있는 도구는 kubectl, helm, k9s, docker, awscli입니다 (git은 eksadm.packages)."
  }
}

# ── EC2 주말 중지 (협의 후 적용) ───────────────────────────────
variable "ec2_weekend_stop" {
  description = "EC2 주말 중지. enabled면 Lambda와 스케줄 생성, schedule_enabled가 true가 되기 전까지는 실행되지 않음"
  type = object({
    enabled          = optional(bool, false)
    schedule_enabled = optional(bool, false)
    stop_schedule    = optional(string, "cron(0 21 ? * FRI *)")
    start_schedule   = optional(string, "cron(0 7 ? * MON *)")
    timezone         = optional(string, "Asia/Seoul")
    dry_run          = optional(bool, false)
  })
  default = {}
}

variable "ec2_subnet_access" {
  description = "EC2 서브넷에서 접근할 종류 (서브넷 태그 Access-<종류> = true → DB·EFS 등이 이 대역을 SG 기본 허용에 넣음)"
  type        = list(string)
  default     = ["db", "efs"]
}

variable "ssh_port" {
  description = <<-EOT
    SSH 포트 (사이트 전체 하나, 고객 협의값). 기본 22
      서버: 처음 만들 때 user_data로 sshd 포트를 바꿈 (이후 변경은 서버에서 직접. Terraform은 기존 서버를 바꾸지 않음)
      SG: SG 규칙 CSV의 포트 칸에 ssh라고 쓰면 이 값 (예: common,1,ingress,tcp,ssh,ssh,pl:access_ctl,...)
  EOT
  type        = number
  default     = 22

  validation {
    condition     = var.ssh_port == 22 || (var.ssh_port >= 1024 && var.ssh_port <= 65535)
    error_message = "ssh_port는 22 또는 1024~65535여야 합니다 (잘 알려진 포트와 겹치지 않게)."
  }
}
