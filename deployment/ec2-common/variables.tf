############################################################
# 공통
############################################################
variable "network" {
  description = "01-network contract (Parameter Store /iac/<site>/01-network/* 묶음을 합친 값)"
  type        = any
}

variable "name" {
  description = "stack 이름. 폴더 이름과 같게 둡니다 (Stack 태그, 리소스 이름 접두어)"
  type        = string
  default     = "ec2-common"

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
# 공통 SG 규칙 (sg.tf) — src/sg_rules.csv에서 읽음
############################################################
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
# 암호화
############################################################
variable "logs_kms_key_arn" {
  description = "로그 그룹 암호화 CMK (00-bootstrap의 logs 키). null이면 CloudWatch Logs 기본 암호화"
  type        = string
  default     = null
}

############################################################
# EBS 자동 증설·주말 중지 Lambda는 02-shared (deployment/ec2-ops, 2026-12-04 이동)
#   여기서는 02-shared 계약 값만 받아 ec2-<용도>에 넘김 (알람이 호출할 Lambda ARN, 태그 키)
############################################################
variable "ebs_grow" {
  description = "02-shared 계약 shared.ebs_grow { enabled, lambda_arn, tag_key, alarm_mark }. 없으면 꺼짐"
  type = object({
    enabled    = bool
    lambda_arn = optional(string)
    tag_key    = optional(string, "EBS_AUTO_GROW")
    alarm_mark = optional(string, "-ebsgrow-")
  })
  default = { enabled = false }
}

variable "subnet_access" {
  description = "EC2 서브넷에서 접근할 종류 (서브넷 태그 Access-<종류> = true). 그 종류(DB, EFS 등)가 이 대역을 SG 기본 허용에 넣음"
  type        = list(string)
  default     = ["db", "efs"]

  validation {
    condition     = alltrue([for a in var.subnet_access : contains(["db", "efs", "cache"], a)])
    error_message = "subnet_access는 db, efs, cache 중에서 고릅니다."
  }
}

variable "tag_lookup" {
  description = "태그 Use-ec2 서브넷 조회 (기본 true). 같은 실행에서 VPC를 만드는 테스트에서만 false"
  type        = bool
  default     = true
}

variable "ssh_port" {
  description = "SSH 포트 (03-compute ssh_port). 처음 만들 때 user_data로 적용, SG CSV 포트 칸의 ssh"
  type        = number
  default     = 22
}

variable "operation" {
  description = "운영 모드인지 (operation_mode = \"enable\"). 운영 모드면 01-network 접근자 목록 중 operation = false인 목록(project_adm, project_dev)을 빼서 project_access 수행사 SSH도 없음"
  type        = bool
  default     = false
}

variable "environment" {
  description = "환경 (dev, stg, prd). CSV 파일 고르기: <이름>.<환경>.csv → 없으면 <이름>.csv. null이면 공통 파일만"
  type        = string
  default     = null
}

variable "purpose_sgs" {
  description = <<-EOT
    용도별 SG (용도 → 만들 SG 역할 목록: app, acc, alb). 03-compute가 서버 입력에서 정해 넘김
      app : <np>-sg-<용도>-01      (서비스 포트, 항상)
      acc : <np>-sg-<용도>acc-01   (다른 시스템 연동, sg_rules.csv에 acc 줄이 있을 때만)
      alb : <np>-sg-<용도>alb-01   (ALB를 켠 용도만)
    규칙은 deployment/ec2-app이 붙임. SG를 여기서 먼저 만들어 용도끼리 서로 참조(sg:<용도>.<sg>)해도 순환이 없음
  EOT
  type        = map(list(string))
  default     = {}

  validation {
    condition     = alltrue([for p, sgs in var.purpose_sgs : can(regex("^[a-z][a-z0-9]*$", p)) && alltrue([for s in sgs : contains(["app", "acc", "alb"], s)])])
    error_message = "purpose_sgs: 용도 이름은 소문자·숫자, SG 역할은 app, acc, alb 중에서."
  }
}

variable "project_access" {
  description = "수행사 SSH 허용 (사이트 전체, 기본 false). true면 01-network 접근자 목록 중 수행사 목록(project_adm, project_dev: operation = false)을 공통 SG에 ssh_port로 허용. 운영 모드(operation)면 목록이 빠져 규칙도 없음"
  type        = bool
  default     = false
}
