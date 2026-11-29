############################################################
# rds-common 입력 (03-database가 넘김)
############################################################
variable "network" {
  description = "01-network contract (Parameter Store /iac/<site>/01-network/* 묶음을 합친 값)"
  type        = any
}

variable "name" {
  description = "stack 이름 (리소스 이름·태그에 사용)"
  type        = string
  default     = "rds-common"
}

variable "common_tags" {
  description = "사이트 공통 선택 태그"
  type        = map(string)
  default     = {}
}

variable "central_kms_key_arns" {
  description = "조직 중앙 계정 CMK (용도 → 키 ARN). rds가 있으면 이 계정에 RDS 키를 만들지 않고 그 키를 씀"
  type        = map(string)
  default     = {}
}

variable "kms_key_administrators" {
  description = "RDS 키 관리자 (IAM role/user ARN). 비우면 계정 root 정책으로만 관리"
  type        = list(string)
  default     = []
}

variable "protect_kms_keys" {
  description = "RDS 키 삭제 보호 (단계 루트 operation_mode / deletion_protection.kms_keys). true면 삭제 불가, 대기 30일"
  type        = bool
  default     = false
}

variable "enable_enhanced_monitoring" {
  description = "향상된 모니터링 역할 생성 (DB 중 monitoring_interval > 0이 하나라도 있으면 03-database가 켬)"
  type        = bool
  default     = false
}

variable "enable_nlb_sync" {
  description = "NLB 대상 동기화 Lambda 생성 (NLB를 쓰는 DB가 하나라도 있으면 03-database가 켬)"
  type        = bool
  default     = false
}

variable "shared_nlb" {
  description = "공유 NLB (null이면 만들지 않음). nlb.mode = shared인 DB가 리스너(DB port)를 붙임. private_ips: AZ → 고정 IP (비우면 AWS가 정하고 NLB를 지울 때까지 유지)"
  type = object({
    private_ips = optional(map(string), {})
  })
  default = null
}

variable "logs_kms_key_arn" {
  description = "동기화 Lambda 로그 그룹 암호화 키 (00-bootstrap logs 키)"
  type        = string
  default     = null
}

variable "protect_nlb" {
  description = "NLB 삭제 보호 (operation_mode / deletion_protection.rds)"
  type        = bool
  default     = false
}

variable "subnet_cidrs" {
  description = "DB 서브넷 CIDR (AZ 끝 글자 → CIDR). null이면 01-network 배치 규칙 계산값. 01-network purpose_subnets에 use = db 서브넷이 있으면 쓰지 않음"
  type        = map(string)
  default     = null

  validation {
    condition     = var.subnet_cidrs == null || alltrue([for k, c in coalesce(var.subnet_cidrs, {}) : can(cidrhost(c, 0)) && cidrsubnet(c, 0, 0) == c && tonumber(split("/", c)[1]) >= 16 && tonumber(split("/", c)[1]) <= 28])
    error_message = "subnet_cidrs의 CIDR 형식이 올바르지 않습니다 (네트워크 주소로 시작, /16~/28)."
  }
}

variable "enable_nlb_any" {
  description = "NLB를 쓰는 DB가 하나라도 있는지 (03-database가 켬). 켜면 NLB 서브넷(태그 Use-nlb)을 조회"
  type        = bool
  default     = false
}

variable "placement" {
  description = "DB 위치 협의값: routable (사내망에서 직접 접속) | internal (내부 대역 100.64.0.0/16, VPC 안만. 사내망은 NLB로). 실제 DB 서브넷 대역이 다르면 plan에서 막음"
  type        = string

  validation {
    condition     = contains(["routable", "internal"], var.placement)
    error_message = "placement(db_placement)는 routable 또는 internal이어야 합니다."
  }
}
