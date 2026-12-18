############################################################
# ec2-app 입력: 용도 하나 (03-compute가 용도마다 한 번씩 호출)
#   servers·volumes·alb·autoscale·policy_arns는 module repo _ec2_app_csv의 apps[<용도>] 모양 그대로
############################################################
variable "common" {
  description = "ec2-common의 contract 출력 (서브넷, 공통 SG, 용도 SG, network-base 정보 포함)"
  type        = any
}

variable "purpose" {
  description = "용도 이름 (소문자·숫자). 리소스 이름 <np>-<유형>-<용도>-<순번>, Stack 태그 ec2-<용도>"
  type        = string

  validation {
    condition     = can(regex("^[a-z][a-z0-9]*$", var.purpose)) && var.purpose != "common"
    error_message = "purpose는 소문자로 시작하는 소문자·숫자만 (common 제외)."
  }
}

variable "servers" {
  description = "고정 서버 (no → 서버). 한 대 이상"
  type = map(object({
    no               = number
    nn               = string
    ami              = string
    instance_type    = string
    az               = optional(string) # AZ 약자 (a, c …). null이면 첫 AZ
    root_volume_size = number
    root_auto_grow   = optional(number) # 루트 자동 증설 상한 GiB (null이면 끔)
    backup_plans     = optional(list(string), [])
    key_pair_name    = optional(string)
    weekend_stop     = optional(bool, false)
  }))

  validation {
    condition     = length(var.servers) > 0
    error_message = "servers가 비어 있습니다 (용도마다 서버 한 대 이상)."
  }
}

variable "volumes" {
  description = "데이터 디스크 (\"<server_no>-<no>\" → 디스크). 고정 서버에만 붙음"
  type = map(object({
    server_no     = string
    no            = string
    device_name   = string
    volume_size   = number
    volume_type   = optional(string, "gp3")
    mount_point   = optional(string)
    fs_type       = optional(string, "xfs")
    mount_options = optional(string, "defaults,nofail")
    auto_grow     = optional(number) # 자동 증설 상한 GiB (null이면 끔)
  }))
  default = {}
}

variable "alb" {
  description = "ALB (null이면 만들지 않음)"
  type = object({
    internal          = optional(bool, true)
    record_name       = optional(string)
    app_port          = optional(number, 8080)
    health_check_path = optional(string, "/")
    waf_acl_arn       = optional(string)
  })
  default = null
}

variable "autoscale" {
  description = "자동 확장 (null이면 만들지 않음). 고정 서버 + 확장 서버 ASG 0 ~ max_extra"
  type = object({
    max_extra                      = number
    ami                            = optional(string) # null이면 첫 서버(first_server)로 최초 이미지를 한 번 만듦
    instance_type                  = string
    scale_out                      = optional(number, 80)
    scale_in                       = optional(number, 50)
    first_server                   = number
    image_reboot                   = optional(bool, false)
    refresh_min_healthy_percentage = optional(number, 90)
  })
  default = null
}

variable "policy_arns" {
  description = "용도 IAM 역할에 더할 정책 (no → ARN). SSM 접속·CloudWatch Agent 정책은 항상 포함"
  type        = map(string)
  default     = {}
}

variable "sg_rules" {
  description = "이 용도 SG 규칙 (03-compute src/sg_rules.csv 중 이 용도 행, 값은 문자열, _line = 위치). sg 열: app, acc, alb"
  type        = list(map(string))
  default     = []
}

variable "sg_rules_source" {
  description = "오류 메시지에 보일 SG 규칙 위치"
  type        = string
  default     = "03-compute/src/sg_rules.csv"
}

variable "common_tags" {
  description = "tfvars에서 정의하는 사이트 공통 태그"
  type        = map(string)
  default     = {}
}

############################################################
# 사이트 전체 값 (03-compute tfvars, 용도마다 다르지 않음)
############################################################
variable "kms_key_id" {
  description = "EBS 암호화 CMK (00-bootstrap ebs 키). null이면 계정 EBS 기본 키"
  type        = string
  default     = null
}

variable "protect_volumes" {
  description = "서버 삭제 후 EBS 볼륨 유지 (operation_mode / deletion_protection.ec2_volumes)"
  type        = bool
  default     = false
}

variable "alb_deletion_protection" {
  description = "ALB 삭제 보호 (operation_mode / deletion_protection.alb)"
  type        = bool
  default     = false
}

variable "alb_certificate_arn" {
  description = "HTTPS 인증서 ARN (02-shared). null이면 HTTP(80)만"
  type        = string
  default     = null
}

variable "access_log_bucket" {
  description = "ALB 접근·연결 로그 버킷 이름. null이면 끔"
  type        = string
  default     = null
}

variable "auto_grow" {
  description = "EBS 자동 증설 기준 (루트·데이터 공통, 상한만 서버 입력). 사용률 > threshold% → 크기 + max(increase_percent%, min_increase GiB)"
  type = object({
    threshold        = optional(number, 80)
    increase_percent = optional(number, 20)
    min_increase     = optional(number, 10)
  })
  default = {}

  validation {
    condition     = var.auto_grow.threshold > 0 && var.auto_grow.threshold < 100 && var.auto_grow.increase_percent > 0 && var.auto_grow.min_increase >= 1
    error_message = "auto_grow: threshold는 1~99, increase_percent는 1 이상, min_increase는 1 GiB 이상."
  }
}

variable "agent_log_groups" {
  description = "미리 만들 Agent 로그 그룹 (이름 → 설명). 이름은 /<VPC 이름>/ec2/<np>-ec2-<용도>/<이름>, 용도의 서버가 같이 씀 (스트림 = 서버 ID)"
  type        = map(string)
  default = {
    messages = "OS 로그 (RHEL계열 /var/log/messages, Debian계열 /var/log/syslog)"
    secure   = "인증 로그 (RHEL계열 /var/log/secure, Debian계열 /var/log/auth.log)"
  }
}

variable "log_retention_days" {
  description = "CloudWatch 로그 보관 기간 (일)"
  type        = number
  default     = 14
}

variable "enable_cloudwatch_agent" {
  description = "CloudWatch Agent 설치·설정 (SSM 연결로 src/cwagent_setup.sh)"
  type        = bool
  default     = true
}

variable "cloudwatch_agent_schedule" {
  description = "Agent 설정을 다시 적용할 주기 (예: rate(7 days)). null이면 만들 때와 바뀔 때만"
  type        = string
  default     = null
}

variable "sg_rule_limit" {
  description = "SG 하나의 방향별 규칙 한도 (AWS 기본 60)"
  type        = number
  default     = 60
}

variable "subnet_lookup" {
  description = "태그 Use-ec2-<용도> 서브넷 조회 (기본 true). 같은 실행에서 VPC를 만드는 테스트에서만 false"
  type        = bool
  default     = true
}
