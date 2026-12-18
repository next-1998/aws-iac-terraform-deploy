############################################################
# 03-compute 입력
#   서버는 src/*.csv (엑셀 시트마다 CSV, 기본) 또는 tfvars ec2_* 중 하나 (ec2_input). 열 정의는 src/README.md
############################################################

# ── EC2 입력 고르기 ───────────────────────────────────────────
variable "ec2_input" {
  description = <<-EOT
    EC2 서버 입력을 어디서 읽을지 (하나만 씀)
      csv    (기본): src/servers.csv(필수), purposes.csv, volumes.csv, sg_rules.csv, policies.csv
      tfvars       : ec2_servers(필수), ec2_purposes, ec2_volumes, ec2_sg_rules, ec2_policies
    고르지 않은 쪽에 값이 있으면 쓰지 않고 plan 경고만
  EOT
  type        = string
  default     = "csv"

  validation {
    condition     = contains(["csv", "tfvars"], var.ec2_input)
    error_message = "ec2_input은 csv 또는 tfvars입니다."
  }
}

# tfvars 입력 (ec2_input = "tfvars"일 때만). 칸 이름은 CSV 열과 같음, 값은 문자열·숫자·true/false. 키는 구분용 (권장: 서버 <용도>-<no>)
#   예) ec2_servers = { "frontend-1" = { purpose = "frontend", no = 1, ami = "ami-…", az = "a" } }
variable "ec2_servers" {
  description = "서버 (servers.csv와 같은 칸): purpose, no, ami(필수), instance_type, az, root_volume_size, root_auto_grow_max, backup_plan, key_pair_name, weekend_stop"
  type        = map(map(string))
  default     = {}
}

variable "ec2_purposes" {
  description = "용도별 추가 설정 (purposes.csv와 같은 칸, ALB·자동 확장이 필요한 용도만)"
  type        = map(map(string))
  default     = {}
}

variable "ec2_volumes" {
  description = "데이터 디스크 (volumes.csv와 같은 칸)"
  type        = map(map(string))
  default     = {}
}

variable "ec2_sg_rules" {
  description = "용도 SG 규칙 (sg_rules.csv와 같은 칸: purpose, sg, no, direction, protocol, from_port, to_port, source, description)"
  type        = map(map(string))
  default     = {}
}

variable "ec2_policies" {
  description = "용도 IAM 역할에 더할 정책 (policies.csv와 같은 칸: purpose, no, policy_arn)"
  type        = map(map(string))
  default     = {}
}

# ── 사이트 전체 값 (용도마다 다를 이유가 없는 값) ────────────────
variable "project_access" {
  description = <<-EOT
    수행사 SSH 허용 (사이트 전체, 기본 false, 고객 PM·보안팀 협의)
      true면 모든 EC2 공통 SG에 01-network 접근자 목록 project_adm·project_dev(prefix list) → ssh_port
      구축 기간에 켜고 운영 전환 때 끔. 운영 모드(operation_mode = enable)면 켜도 수행사 목록은 빠짐
  EOT
  type        = bool
  default     = false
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

variable "log_retention_days" {
  description = "CloudWatch Agent 로그 보관 기간 (일). 장기 보관은 00-bootstrap이 S3로"
  type        = number
  default     = 14
}

variable "enable_cloudwatch_agent" {
  description = "CloudWatch Agent 설치·설정 (OS 로그, 자동 확장·자동 증설 지표). 끄면 자동 확장·자동 증설이 동작하지 않음"
  type        = bool
  default     = true
}

variable "cloudwatch_agent_schedule" {
  description = "Agent 설정을 다시 적용할 주기 (예: rate(7 days)). null이면 만들 때와 서버·스크립트가 바뀔 때만"
  type        = string
  default     = null
}

variable "sg_rule_limit" {
  description = "SG 하나의 방향별 규칙 한도 (AWS 기본 60). Service Quotas로 올렸으면 그 값"
  type        = number
  default     = 60
}

variable "auto_grow" {
  description = "EBS 자동 증설 기준 (루트·데이터 공통, 상한만 servers·volumes). 사용률 > threshold% → 크기 + max(increase_percent%, min_increase GiB)"
  type = object({
    threshold        = optional(number, 80)
    increase_percent = optional(number, 20)
    min_increase     = optional(number, 10)
  })
  default = {}
}
