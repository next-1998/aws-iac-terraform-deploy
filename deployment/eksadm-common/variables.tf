variable "network" {
  description = "01-network contract (Parameter Store /iac/<site>/01-network/* 묶음을 합친 값)"
  type        = any
}

variable "name" {
  description = "stack 이름 (Stack 태그, ResourceKey)"
  type        = string
  default     = "eksadm-common"
}

variable "common_tags" {
  description = "tfvars에서 정의하는 사이트 공통 태그"
  type        = map(string)
  default     = {}
}

variable "ssh_port" {
  description = "SSH 포트 (사이트 전체 하나, 03-compute ssh_port와 같은 값). 22가 아니면 처음 만들 때 user_data로 sshd 포트를 바꿈"
  type        = number
  default     = 22
}

variable "operation" {
  description = "운영 모드면 수행자 접근자 목록(project_adm, project_dev, 01-network access_lists의 operation = false)을 뺌"
  type        = bool
  default     = false
}

variable "logs_kms_key_arn" {
  description = "로그 그룹 암호화 CMK (00-bootstrap logs 키)"
  type        = string
  default     = null
}

variable "sg_rules_csv" {
  description = "서버 접근 SG 규칙 CSV 내용. null이면 deployment/ec2-common/src/sg_rules.csv (모든 EC2 서버와 같은 서버 접근 규칙)"
  type        = string
  default     = null
}

variable "sg_rule_limit" {
  description = "SG 하나의 방향별 규칙 한도 (AWS 기본 60)"
  type        = number
  default     = 60
}

variable "ebs_grow" {
  description = "02-shared 계약 shared.ebs_grow { enabled, lambda_arn, tag_key, alarm_mark } (EBS 자동 증설 Lambda, deployment/ec2-ops). 없으면 꺼짐"
  type = object({
    enabled    = bool
    lambda_arn = optional(string)
    tag_key    = optional(string, "EBS_AUTO_GROW")
    alarm_mark = optional(string, "-ebsgrow-")
  })
  default = { enabled = false }
}

variable "environment" {
  description = "환경 (dev, stg, prd). CSV 파일 고르기: <이름>.<환경>.csv → 없으면 <이름>.csv. null이면 공통 파일만"
  type        = string
  default     = null
}
