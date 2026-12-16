############################################################
# 공통
############################################################
variable "common" {
  description = "eksadm-common의 contract 출력 (서브넷, 서버 접근 SG, network-base 정보 포함. ec2-common contract와 같은 모양)"
  type        = any
}

variable "name" {
  description = "stack 이름. 폴더 이름과 같게 둡니다 (Stack 태그, 리소스 이름 접두어)"
  type        = string
  default     = "ec2-eksadm"

  validation {
    condition     = can(regex("^[a-z0-9][a-z0-9-]*$", var.name))
    error_message = "name은 소문자, 숫자, '-'만 사용할 수 있습니다."
  }
}

variable "common_tags" {
  description = "tfvars에서 정의하는 사이트 공통 태그"
  type        = map(string)
  default     = {}
}

############################################################
# 보안 그룹 (sg.tf)
############################################################

############################################################
# IAM (iam.tf)
############################################################
variable "policy_arns" {
  description = "role에 추가로 연결할 관리형 정책. 키: 식별 이름, 값: 정책 ARN (SSM 접속, CloudWatch Agent 정책은 항상 포함되어 뺄 수 없음)"
  type        = map(string)
  default     = {}
}

############################################################
# EC2 (ec2.tf)
############################################################
variable "ami" {
  description = "EC2 AMI ID"
  type        = string
}

variable "instance_type" {
  description = "EC2 인스턴스 타입"
  type        = string
  default     = "t3.small"
}

variable "instance_az" {
  description = "EC2를 둘 AZ. null이면 subnets의 첫 번째 AZ"
  type        = string
  default     = null
}

variable "root_volume_size" {
  description = "루트 볼륨 크기 (GiB). root_auto_grow를 켜면 처음 크기 (실제 크기가 더 크면 실제 크기 유지)"
  type        = number
  default     = 30
}

variable "ebs_volumes" {
  description = <<-EOT
    데이터 볼륨 (서버 생성 후 따로 만들어 붙임, volumes.tf). 크기는 늘리기만 가능
      device_name   : 장치 이름 (예: /dev/sdf). 바꾸면 볼륨이 다시 만들어짐
      mount_point   : 마운트 경로. null이면 붙이기만 함. 있으면 SSM으로 포맷(처음만)·마운트·fstab 등록 (src/mount_volumes.sh)
      fs_type       : xfs(기본) | ext4
      mount_options : fstab 옵션 (기본 defaults,nofail)
      auto_grow     : 자동 증설 (null이면 끔, autogrow.tf). mount_point가 있어야 함. { max_size = 상한 GiB, threshold = 80, increase_percent = 20, min_increase = 10 }
    예: [{ device_name = "/dev/sdf", volume_size = 100, mount_point = "/data" }]
  EOT
  type = list(object({
    device_name   = string
    volume_size   = number
    volume_type   = optional(string, "gp3")
    mount_point   = optional(string)
    fs_type       = optional(string, "xfs")
    mount_options = optional(string, "defaults,nofail")
    auto_grow     = optional(object({ max_size = number, threshold = optional(number, 80), increase_percent = optional(number, 20), min_increase = optional(number, 10) }))
  }))
  default = []

  validation {
    condition     = length(distinct([for v in var.ebs_volumes : v.device_name])) == length(var.ebs_volumes)
    error_message = "ebs_volumes에 같은 device_name이 두 번 있습니다."
  }
  validation {
    # 마운트 경로: 절대 경로, 허용 문자만 (스크립트 입력 구분자 '|'·따옴표 방지), 시스템 경로 금지
    condition = alltrue([for v in var.ebs_volumes : v.mount_point == null || (
      can(regex("^/[A-Za-z0-9._/-]+$", v.mount_point)) &&
      !contains(["/", "/bin", "/boot", "/dev", "/etc", "/lib", "/lib64", "/proc", "/root", "/run", "/sbin", "/sys", "/usr", "/var", "/tmp", "/home"], trimsuffix(v.mount_point, "/"))
    )])
    error_message = "mount_point는 /로 시작하는 경로(영문, 숫자, . _ - /)여야 하고 /, /boot, /etc, /usr, /var, /tmp, /home 같은 시스템 경로는 쓸 수 없습니다 (그 아래 하위 경로는 가능, 예: /var/app)."
  }
  validation {
    condition     = length(distinct(compact([for v in var.ebs_volumes : v.mount_point == null ? null : trimsuffix(v.mount_point, "/")]))) == length(compact([for v in var.ebs_volumes : v.mount_point == null ? null : trimsuffix(v.mount_point, "/")]))
    error_message = "ebs_volumes에 같은 mount_point가 두 번 있습니다."
  }
  validation {
    condition     = alltrue([for v in var.ebs_volumes : v.auto_grow == null || v.mount_point != null])
    error_message = "auto_grow를 켠 볼륨은 mount_point가 있어야 합니다 (마운트 경로의 사용률로 판단)."
  }
  validation {
    condition     = alltrue([for v in var.ebs_volumes : v.auto_grow == null || try(v.auto_grow.max_size > v.volume_size && v.auto_grow.max_size <= 16384 && v.auto_grow.threshold > 0 && v.auto_grow.threshold < 100 && v.auto_grow.increase_percent > 0 && v.auto_grow.min_increase >= 1, false)])
    error_message = "auto_grow: max_size는 volume_size보다 크고 16384 GiB 이하, threshold는 1~99, increase_percent는 1 이상, min_increase는 1 GiB 이상이어야 합니다."
  }
  validation {
    condition     = alltrue([for v in var.ebs_volumes : contains(["xfs", "ext4"], v.fs_type)])
    error_message = "fs_type은 xfs 또는 ext4여야 합니다."
  }
  validation {
    condition     = alltrue([for v in var.ebs_volumes : can(regex("^[a-z0-9_,=.-]+$", v.mount_options))])
    error_message = "mount_options는 fstab 옵션 형식(예: defaults,nofail,noatime)이어야 합니다."
  }
}

variable "kms_key_id" {
  description = "EBS 암호화 CMK. null이면 계정 EBS 기본 CMK (00-bootstrap의 ebs 키: 중앙 키 또는 이 계정 키). 서버별로 키를 따로 둘 때만 지정"
  type        = string
  default     = null
}

variable "user_data" {
  description = "user_data 스크립트 (렌더링된 문자열)"
  type        = string
  default     = null
}

variable "weekend_stop_enable" {
  description = "주말 자동 중지 대상 여부. EC2와 EBS에 WEEKEND_STOP_ENABLE 태그로 붙습니다 (주말 중지 Lambda가 읽음)"
  type        = bool
  default     = false
}

variable "sg_rules_csv" {
  description = "SG 규칙 CSV 내용. null(기본값)이면 src/sg_rules.csv를 읽음 (테스트나 다른 파일을 쓸 때만 지정)"
  type        = string
  default     = null
}

variable "sg_rule_limit" {
  description = "SG 하나의 방향별 규칙 한도 (AWS 기본 60). Service Quotas로 올렸으면 그 값으로"
  type        = number
  default     = 60
}

############################################################
# CloudWatch Agent 로그 그룹 (logs.tf)
############################################################
variable "agent_log_groups" {
  description = "미리 만들 Agent 로그 그룹 (이름 → 설명). 이름은 /<VPC 이름>/ec2/<서버 이름>/<이름>. messages, secure는 Agent 기본 설정이 씀. 그 밖의 이름은 껍데기만 만듦"
  type        = map(string)
  default = {
    messages = "OS 로그 (RHEL계열 /var/log/messages, Debian계열 /var/log/syslog)"
    secure   = "인증 로그 (RHEL계열 /var/log/secure, Debian계열 /var/log/auth.log)"
  }

  validation {
    condition     = alltrue([for k, v in var.agent_log_groups : can(regex("^[a-z0-9][a-z0-9-]*$", k))])
    error_message = "agent_log_groups 이름은 소문자, 숫자, '-'만 쓸 수 있습니다."
  }
}

variable "log_retention_days" {
  description = "CloudWatch 로그 보관 기간 (일). 기본 14 (장기 보관은 S3)"
  type        = number
  default     = 14
}

variable "enable_cloudwatch_agent" {
  description = "CloudWatch Agent 설치·설정 (SSM 연결로 src/cwagent_setup.sh 실행). agent_log_groups에 messages, secure가 있어야 동작"
  type        = bool
  default     = true
}

variable "cloudwatch_agent_schedule" {
  description = "Agent 설정을 다시 적용할 주기 (예: rate(7 days)). null이면 만들 때와 서버·스크립트가 바뀔 때만 실행"
  type        = string
  default     = null
}

variable "protect_volumes" {
  description = "서버 삭제 후 EBS 볼륨 유지 (단계 루트 operation_mode / deletion_protection.ec2_volumes). false면 서버와 같이 삭제"
  type        = bool
  default     = false
}

variable "peer_sg_ids" {
  description = <<-EOF2
    다른 SG (이름 → ID). sg_rules.csv에서 sg:<이름>으로 참조. 04-eks는 넘기지 않음 (빈 값)
    ID는 apply 전까지 몰라도 됨 (이름으로 참조하므로 처음 배포에도 한 번에 적용)
  EOF2
  type        = map(string)
  default     = {}
}

############################################################
# EBS 자동 증설 (autogrow.tf)
#   디스크 사용률(CloudWatch Agent) > threshold% → 크기 + max(increase_percent%, min_increase GiB), max_size까지
#   02-shared 증설 Lambda(deployment/ec2-ops)가 늘리고 파일시스템까지 확장. 같은 볼륨은 6시간에 한 번만 (AWS 제한)
#   켠 볼륨은 실제 크기가 tfvars보다 크면 실제 크기를 유지 (줄이려다 실패하지 않음). tfvars를 더 크게 하면 그 값으로 늘어남
############################################################
variable "root_auto_grow" {
  description = "루트 볼륨 자동 증설 (null이면 끔). { max_size = 상한 GiB, threshold = 80, increase_percent = 20, min_increase = 10 }"
  type = object({
    max_size         = number
    threshold        = optional(number, 80)
    increase_percent = optional(number, 20)
    min_increase     = optional(number, 10)
  })
  default = null

  validation {
    condition     = var.root_auto_grow == null || try(var.root_auto_grow.threshold > 0 && var.root_auto_grow.threshold < 100 && var.root_auto_grow.increase_percent > 0 && var.root_auto_grow.min_increase >= 1, false)
    error_message = "root_auto_grow: threshold는 1~99, increase_percent는 1 이상, min_increase는 1 GiB 이상이어야 합니다."
  }
  validation {
    condition     = var.root_auto_grow == null || try(var.root_auto_grow.max_size > var.root_volume_size && var.root_auto_grow.max_size <= 16384, false)
    error_message = "root_auto_grow.max_size는 root_volume_size보다 크고 16384 GiB 이하여야 합니다."
  }
}

variable "backup_plans" {
  description = "AWS Backup 플랜 이름 목록 (02-shared backup_plans). 고정 서버에 태그 Backup-<플랜> = true를 플랜마다 붙여 백업 대상이 됨 (서버 + 붙은 볼륨 전체 이미지, 확장 서버는 제외). 빈 목록이면 태그 없음. 예: [daily]"
  type        = list(string)
  default     = []

  validation {
    condition     = alltrue([for p in var.backup_plans : can(regex("^[a-z0-9-]{1,20}$", p))])
    error_message = "backup_plans는 02-shared 플랜 이름(소문자, 숫자, '-')이어야 합니다."
  }
}

variable "key_pair_name" {
  description = "EC2 key pair 이름 (담당자가 이 계정·리전에 미리 만들고 pem을 전달한 것). null이면 key pair 없음 (Session Manager로만 접속). 서버를 만들 때만 적용"
  type        = string
  default     = null
}

variable "project_access" {
  description = "프로젝트 수행자 접근자 목록(project_adm, project_dev)을 이 서버 접근자 SG에 붙일지 (협의값, 04-eks에서 필수)"
  type        = bool
  default     = false
}

############################################################
# 운영 도구 (tools.tf)
#   00-bootstrap 도구 버킷에서 SSM Agent가 받고(서버에 AWS CLI 불필요) sha256을 확인한 뒤 설치 (src/tools_install.sh)
#   같은 버전이 이미 있으면(고객 보안 이미지에 포함 등) 건너뜀. 버전을 바꾸면 다시 실행되어 교체
#   버킷 경로: <도구>/<버전>/linux-<amd64|arm64>/<파일>  (아키텍처는 AMI에서 확인)
#     kubectl → kubectl   helm → helm   k9s → k9s   (압축을 푼 실행 파일 하나)
#     docker  → docker.tgz (download.docker.com 정적 바이너리 tgz 그대로)
#     awscli  → awscli.zip (AWS CLI v2 설치 zip 그대로)
############################################################
variable "tools_bucket" {
  description = "도구 버킷 이름 (00-bootstrap /iac/_account/00-bootstrap/tools). 04-eks가 넘겨 줌"
  type        = string
}

variable "tools_kms_key_arn" {
  description = "도구 버킷 암호화 키 (00-bootstrap s3 키 또는 중앙 키). 내려받을 때 복호화 권한"
  type        = string
  default     = null
}

variable "tools" {
  description = <<-EOT
    설치할 도구 (이름 → { version, sha256 }). 넣은 것만 설치. sha256은 버킷에 올린 파일의 값 (서버 아키텍처용)
      kubectl : EKS 클러스터 버전과 minor ±1 안 (예: 클러스터 1.33 → 1.32~1.34)
      helm    : 3.x
      k9s     : 0.x
      docker  : 정적 바이너리 (dockerd, containerd, runc, docker). systemd 서비스 docker로 등록·시작, docker 그룹 생성
      awscli  : AWS CLI v2 (/usr/local/aws-cli, /usr/local/bin/aws)
    예: { kubectl = { version = "1.33.4", sha256 = "<64자리>" }, docker = { version = "29.1.2", sha256 = "<64자리>" } }
  EOT
  type = map(object({
    version = string
    sha256  = string
  }))
  default = {}

  validation {
    condition     = alltrue([for k in keys(var.tools) : contains(["kubectl", "helm", "k9s", "docker", "awscli"], k)])
    error_message = "tools에 쓸 수 있는 도구는 kubectl, helm, k9s, docker, awscli입니다."
  }
  validation {
    condition     = alltrue([for t in values(var.tools) : can(regex("^[0-9]+[.][0-9]+[.][0-9]+$", t.version)) && can(regex("^[0-9a-f]{64}$", t.sha256))])
    error_message = "tools의 version은 x.y.z(앞에 v 없이), sha256은 소문자 16진수 64자리여야 합니다."
  }
}

variable "docker_data_root" {
  description = "docker 데이터 위치 (이미지·컨테이너). null이면 /var/lib/docker (루트 볼륨). 데이터 볼륨을 쓰면 그 아래 경로 (예: /data/docker)"
  type        = string
  default     = null

  validation {
    condition     = var.docker_data_root == null || can(regex("^/[A-Za-z0-9._/-]+$", var.docker_data_root))
    error_message = "docker_data_root는 /로 시작하는 경로(영문, 숫자, . _ - /)여야 합니다."
  }
}

variable "packages" {
  description = <<-EOT
    OS 패키지로 설치할 도구 (dnf/yum/apt). 정적 바이너리가 없는 도구만: git
      AL2023은 OS 저장소가 S3에 있어 폐쇄망에서도 S3 gateway endpoint로 설치됨. 다른 OS는 고객 내부 저장소 필요
      버전은 OS 저장소가 주는 버전 (이미 설치돼 있으면 건너뜀)
    docker를 tools에 넣으면 필요한 iptables도 같은 방식으로 설치 (이미지에 없을 때만)
  EOT
  type        = list(string)
  default     = []

  validation {
    condition     = alltrue([for p in var.packages : contains(["git"], p)])
    error_message = "packages에 쓸 수 있는 도구는 git입니다."
  }
}

variable "environment" {
  description = "환경 (dev, stg, prd). CSV 파일 고르기: <이름>.<환경>.csv → 없으면 <이름>.csv. null이면 공통 파일만"
  type        = string
  default     = null
}
