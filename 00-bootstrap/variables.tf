variable "region" {
  description = "리전"
  type        = string
  default     = "ap-northeast-2"
}

variable "common_tags" {
  description = "tfvars에서 정의하는 공통 태그"
  type        = map(string)
  default     = {}
}

############################################################
# state 버킷 (계정당 하나, 사이트는 경로로 구분: <site>/<단계>/terraform.tfstate)
############################################################
variable "state_bucket_name" {
  description = "state 버킷 이름. null이면 <접두어>-s3-tfstate-01 (naming.tf)"
  type        = string
  default     = null
}

variable "central_kms_key_arns" {
  description = <<-EOT
    조직 중앙 계정의 CMK (용도 → 키 ARN). 넣은 용도는 키를 만들지 않고 중앙 키를 씀. 없으면 이 계정에 CMK를 만듦
      이 단계의 용도: ebs (계정 EBS 기본 키), s3 (S3 버킷), logs (CloudWatch 로그 그룹, 계정 전체), tfstate (state 버킷 전용 키, 분리 옵션)
    다른 단계와 같은 변수 이름이라 tfvars 값을 같이 써도 됨 (이 단계는 위 용도만 읽음)
  EOT
  type        = map(string)
  default     = {}

  validation {
    condition     = alltrue([for k, v in var.central_kms_key_arns : contains(["ebs", "s3", "logs", "sns", "rds", "efs", "cache", "tfstate", "secrets", "backup"], k)])
    error_message = "central_kms_key_arns의 키는 ebs, s3, logs, sns, rds, efs, cache, tfstate, secrets, backup 중 하나여야 합니다."
  }
  validation {
    condition     = alltrue([for k, v in var.central_kms_key_arns : can(regex("^arn:aws[a-z-]*:kms:[a-z0-9-]+:[0-9]{12}:key/[0-9a-f-]+$", v))])
    error_message = "central_kms_key_arns 값은 키 ARN(arn:aws:kms:<리전>:<계정>:key/<ID>)이어야 합니다. alias는 다른 계정에서 쓸 수 없습니다."
  }
  validation {
    # KMS 키는 쓰는 리소스와 같은 리전이어야 함 (다중 리전 키도 이 리전의 복제본 ARN을 넣음)
    condition     = alltrue([for k, v in var.central_kms_key_arns : try(split(":", v)[3] == var.region, false)])
    error_message = "central_kms_key_arns에 이 단계 리전(${var.region})이 아닌 키가 있습니다: ${join(", ", [for k, v in var.central_kms_key_arns : k if try(split(":", v)[3] != var.region, true)])}"
  }
}

variable "tfstate_kms_key_administrators" {
  description = "tfstate 전용 CMK 관리자 (separate_tfstate_key = true일 때) (IAM role/user ARN). 비우면 계정 root 정책으로만 관리. state에는 민감 정보가 있을 수 있어 최소 인원만"
  type        = list(string)
  default     = []
}

############################################################
# 로그 버킷 (VPC Flow Logs, ALB 접근 로그)
#   중앙 로그 계정을 쓰는 경우 create_log_bucket = false로 두고,
#   각 사이트 tfvars에 central_log_bucket_arn을 적습니다.
############################################################
variable "create_log_bucket" {
  description = "이 계정에 로그 버킷을 만들지 여부"
  type        = bool
  default     = true
}

variable "log_bucket_name" {
  description = "로그 버킷 이름. null이면 <접두어>-s3-logs-01 (naming.tf)"
  type        = string
  default     = null
}

variable "log_retention_days" {
  description = "S3 로그 버킷 보관 기간 (일). 지나면 삭제. Flow Logs, ALB 접근 로그, CloudWatch Logs(내보낸 것) 공통. 기본 365일, 최종 보관일은 고객 협의 후 결정"
  type        = number
  default     = 365

  validation {
    # GLACIER(Flexible Retrieval)는 최소 보관 90일: 그 전에 지우면 남은 기간만큼 조기 삭제 요금이 붙음
    condition     = var.log_retention_days >= var.log_transition_glacier_days + 90
    error_message = "log_retention_days(${var.log_retention_days})는 Glacier 전환 시점(log_transition_glacier_days = ${var.log_transition_glacier_days}) + 90일 이상이어야 합니다 (Glacier 최소 보관 90일, 더 일찍 지우면 조기 삭제 요금)."
  }
}

variable "log_noncurrent_version_days" {
  description = "로그 버킷 이전 버전(덮어쓰기·삭제로 남은 버전)을 지울 때까지 일수. 버전 관리는 항상 켜짐"
  type        = number
  default     = 30

  validation {
    condition     = var.log_noncurrent_version_days >= 1
    error_message = "log_noncurrent_version_days는 1 이상이어야 합니다."
  }
}

variable "log_transition_ia_days" {
  description = "Standard-IA로 옮기는 시점 (일). null(기본값)이면 IA 단계 없이 Glacier로 바로. 지정하면 30 이상, Glacier 시점보다 30일 이상 앞이어야 함"
  type        = number
  default     = null

  validation {
    condition     = var.log_transition_ia_days == null || try(var.log_transition_ia_days >= 30, false)
    error_message = "log_transition_ia_days는 null(IA 단계 없음)이거나 30 이상이어야 합니다 (S3 규칙: 생성 후 30일이 지나야 IA로 전환 가능)."
  }
}

variable "log_transition_glacier_days" {
  description = "Glacier(Flexible Retrieval)로 옮기는 시점 (일). 기본 30. Glacier는 최소 보관 90일, 꺼낼 때 시간·비용이 듦"
  type        = number
  default     = 30

  validation {
    condition     = var.log_transition_glacier_days >= 0 && (var.log_transition_ia_days == null || try(var.log_transition_glacier_days >= var.log_transition_ia_days + 30, false))
    error_message = "log_transition_glacier_days는 0 이상이어야 하고, IA 단계를 쓰면 IA 전환 시점보다 30일 이상 뒤여야 합니다 (S3 규칙: IA에 30일 이상 머문 뒤 Glacier로 전환)."
  }
}

############################################################
# 계정·리전 보안 기본값 (account_defaults.tf) — 필수 적용, 끄는 옵션 없음
############################################################
variable "kms_key_administrators" {
  description = "이 단계에서 만드는 CMK(ebs, s3)의 관리자 (IAM role/user ARN). 비우면 계정 root 정책으로만 관리"
  type        = list(string)
  default     = []
}

variable "manage_s3_account_public_access_block" {
  description = "계정 단위 S3 퍼블릭 차단을 이 state에서 관리. 계정 전체 설정이라 여러 리전에서 이 단계를 실행하면 한 리전만 true"
  type        = bool
  default     = null # 비우면 deploy_mode (with_cicd면 false, 그 외 true)
}

variable "manage_ebs_encryption_default" {
  description = "EBS 기본 암호화 켜기 + 기본 키를 ebs CMK로 (리전 단위). null이면 deploy_mode (with_cicd면 false: cicd 00-bootstrap이 관리)"
  type        = bool
  default     = null
}

variable "manage_imds_defaults" {
  description = "새 인스턴스 메타데이터 기본값 IMDSv2 필수 (리전 단위). null이면 deploy_mode (with_cicd면 false)"
  type        = bool
  default     = null
}

variable "separate_tfstate_key" {
  description = "state 버킷 전용 CMK를 따로 만듦 (분리 옵션). false면 s3 키를 같이 씀. 생성 후 바꾸면 state 버킷 암호화 키가 바뀜 (기존 객체는 재암호화되지 않음)"
  type        = bool
  default     = false
}

############################################################
# CloudWatch Logs → S3 (cloudwatch_logs.tf)
############################################################
variable "cloudwatch_logs_to_s3" {
  description = "계정의 모든 CloudWatch 로그 그룹을 S3 로그 버킷으로 내보냄 (장기 보관은 S3에서)"
  type        = bool
  default     = true

  validation {
    # 켰는데 보낼 곳(이 계정 로그 버킷, 버킷 ARN, 중앙 destination)이 하나도 없으면 조용히 꺼지지 않도록 막음
    condition     = !var.cloudwatch_logs_to_s3 || var.create_log_bucket || var.cloudwatch_logs_bucket_arn != null || var.cloudwatch_logs_destination_arn != null
    error_message = "cloudwatch_logs_to_s3 = true인데 보낼 곳이 없습니다. create_log_bucket = true, cloudwatch_logs_bucket_arn, cloudwatch_logs_destination_arn 중 하나를 지정하거나, 내보내지 않으려면 cloudwatch_logs_to_s3 = false로 명시하세요."
  }
}

variable "enable_log_subscription" {
  description = <<-EOT
    계정 구독 정책(모든 로그 그룹 → S3/중앙 destination 전송) 사용 여부 (사용자 결정 2026-12-16: 기본 켬)
      null  : 배포 방식을 따름 (기본) — standalone·service = true, with_cicd = false (같은 계정 cicd 00-bootstrap이 구독. 둘 다 켜면 이중 전송)
      true  : 이 계정·리전의 모든 로그 그룹을 내보냄 (나중에 생기는 로그 그룹 포함)
      false : 내보내기 준비(역할·권한·Firehose)만 만들고 실제 전송은 하지 않음
    계정 단위라 다른 팀 로그도 같이 나갑니다. 여러 팀이 같이 쓰는 계정이면 false를 검토 (CHECKLIST.md 1장)
  EOT
  type        = bool
  default     = null
}

variable "cloudwatch_logs_bucket_arn" {
  description = "CloudWatch 로그를 보낼 버킷 ARN. null이면 이 계정의 로그 버킷. create_log_bucket = false(중앙 로그 버킷)면 지정해야 내보냄"
  type        = string
  default     = null
}

variable "cloudwatch_logs_destination_arn" {
  description = "중앙 로그 계정의 CloudWatch Logs destination ARN (B 방식). 넣으면 이 계정에 Firehose를 만들지 않고 중앙으로 보냄. null이면 이 계정 Firehose → S3 (A 방식)"
  type        = string
  default     = null

  validation {
    condition     = var.cloudwatch_logs_destination_arn == null || can(regex("^arn:aws[a-z-]*:logs:[a-z0-9-]+:[0-9]{12}:destination:.+$", var.cloudwatch_logs_destination_arn))
    error_message = "cloudwatch_logs_destination_arn은 arn:aws:logs:<리전>:<계정>:destination:<이름> 형식이어야 합니다."
  }
  validation {
    # CloudWatch Logs destination은 구독하는 로그 그룹과 같은 리전이어야 함 (AWS 규칙)
    condition     = var.cloudwatch_logs_destination_arn == null || try(split(":", var.cloudwatch_logs_destination_arn)[3] == var.region, false)
    error_message = "cloudwatch_logs_destination_arn의 리전이 이 단계의 리전(${var.region})과 다릅니다. destination은 로그 그룹과 같은 리전이어야 합니다."
  }
}

variable "operation_mode" {
  description = <<-EOT
    운영 모드 (삭제 보호)
      "enable" : 운영. 버킷·KMS 키·NAT EIP 삭제 불가, KMS 삭제 대기 30일, ALB 삭제 보호, EC2 볼륨은 서버 삭제 후에도 남김, RDS 삭제 보호(최종 스냅샷)·Multi-AZ, 백업 볼트 보존
      그 외(null 등, 기본) : 위 항목 모두 삭제 가능 (destroy로 정리. 버킷은 파일까지, KMS 대기 7일, EC2 볼륨도 같이 삭제)
    항목별로 다르게 하려면 deletion_protection에서 선택
    처음 배포할 때 정하고 바꾸지 않습니다 (바꾸면 버킷·KMS 키·EIP가 새로 만들어짐). 모든 단계에 같은 값을 넣습니다
  EOT
  type        = string
  default     = null
}

variable "deletion_protection" {
  description = "항목별 삭제 보호 선택 (true = 삭제 불가, false = 삭제 가능, 비우면 operation_mode를 따름)"
  type = object({
    buckets     = optional(bool) # state·로그 버킷 (00-bootstrap)
    kms_keys    = optional(bool) # KMS 키 (00-bootstrap, 02-shared)
    nat_eip     = optional(bool) # NAT EIP (01-network)
    alb         = optional(bool) # ALB 삭제 보호 (03-compute)
    ec2_volumes = optional(bool) # 서버 삭제 후 EBS 볼륨 유지 (03-compute)
    rds         = optional(bool) # RDS 삭제 보호 + 삭제 시 최종 스냅샷 (03-database)
    cache       = optional(bool) # 캐시 삭제 시 최종 스냅샷 (03-cache)
    backups     = optional(bool) # 백업 볼트 삭제 불가·남은 백업 보존 (02-shared)
  })
  default = {}
}

locals {
  # 항목별 삭제 보호: 항목 값이 있으면 그 값, 없으면 operation_mode = "enable"일 때만 보호 (그 외 값은 모두 기본 = 삭제 가능)
  protect = {
    for k in ["buckets", "kms_keys", "nat_eip", "alb", "ec2_volumes", "rds", "cache", "backups"] :
    k => lookup(var.deletion_protection, k, null) != null ? lookup(var.deletion_protection, k, null) : var.operation_mode == "enable"
  }
}

variable "backup_resource_types" {
  description = <<-EOT
    AWS Backup으로 백업할 리소스 유형 (리전 설정). 리전마다 지원 유형이 달라 그 리전에 없는 유형이 있으면 apply가 실패합니다.
    다른 리전에 배포하면 aws backup describe-region-settings 결과에 있는 유형만 넣습니다. 기본값은 ap-northeast-2 기준 (2026-11)
  EOT
  type        = list(string)
  default = [
    "Aurora", "CloudFormation", "DSQL", "DocumentDB", "DynamoDB", "EBS", "EC2", "EFS", "EKS", "FSx", "Neptune",
    "RDS", "Redshift", "Redshift Serverless", "S3", "SAP HANA on Amazon EC2", "Storage Gateway", "VirtualMachine",
  ]
}

variable "manage_backup_region_settings" {
  description = "AWS Backup 리전 설정(백업할 리소스 유형 켜기)을 이 단계에서 관리. 서드파티 백업을 쓰는 사이트는 false (02-shared enable_backup = false와 같이)"
  type        = bool
  default     = null # 비우면 deploy_mode (with_cicd면 false, 그 외 true)
}

variable "cloudwatch_log_retention_days" {
  description = "이 단계가 만드는 계정 단위 CloudWatch 로그 그룹(예: RDS 향상된 모니터링 RDSOSMetrics)의 보관 일수. 장기 보관은 S3 (log_retention_days)"
  type        = number
  default     = 14
}

variable "manage_rds_os_metrics_log_group" {
  description = <<-EOT
    RDS 향상된 모니터링 로그 그룹(RDSOSMetrics, 계정·리전에 하나)을 미리 만들어 보관 기간·암호화를 정함
    RDS가 이미 만들어 둔 계정이면 apply 전에 가져오기: terraform import 'module.rds_os_metrics_log[0].aws_cloudwatch_log_group.this' RDSOSMetrics
  EOT
  type        = bool
  default     = null # 비우면 deploy_mode (with_cicd면 false, 그 외 true)
}

variable "naming" {
  description = <<-EOT
    이름 규칙의 앞부분 (모든 단계 공통, 계정에서 한 번 정함). 결과: <company>-<service>-<env>-<리전 코드>
      company     : 회사 코드 (예: hw)
      service     : 서비스 코드 (예: iac)
      env         : 환경 코드 (예: dev, stg, prd)
      region_code : 리전 코드. null이면 리전에서 자동 (ap-northeast-2 → an2). 표에 없는 리전만 지정
      vpc         : VPC 이름의 리소스 이름 (예: iactest). VPC 이름 = <접두어>-vpc-<vpc>-01
                    01-network가 이 이름으로 VPC를 만들고, 로그 S3 경로 <VPC 이름>/… 에도 씀
                    (AWS가 정하는 로그 그룹 이름 /aws/rds/… 등은 VPC 이름이 없어 이 값으로 앞에 붙임)
  EOT
  type = object({
    company     = string
    service     = string
    env         = string
    vpc         = string
    region_code = optional(string)
  })

  validation {
    condition     = alltrue([for v in [var.naming.company, var.naming.service, var.naming.env] : can(regex("^[a-z0-9]{1,8}$", v))])
    error_message = "naming의 company, service, env는 소문자·숫자 1~8자여야 합니다 (하이픈 불가: 이름을 하이픈으로 나누기 때문)."
  }
  validation {
    condition     = can(regex("^[a-z0-9]{1,16}$", var.naming.vpc))
    error_message = "naming.vpc는 소문자·숫자 1~16자여야 합니다 (하이픈 불가)."
  }
  validation {
    condition     = var.naming.region_code == null || can(regex("^[a-z0-9]{2,5}$", coalesce(var.naming.region_code, "x")))
    error_message = "naming.region_code는 소문자·숫자 2~5자여야 합니다."
  }
}

variable "environment" {
  description = "파이프라인 ENV 값 (-var environment=, dev·stg·prd). 넣으면 naming.env와 같아야 함 → 계정에 기록하는 naming.env가 accounts.csv 환경과 맞음. PC에서 실행하면 비워 둠"
  type        = string
  default     = null

  validation {
    condition     = var.environment == null || (contains(["dev", "stg", "prd"], coalesce(var.environment, "x")) && var.environment == var.naming.env)
    error_message = "environment(파이프라인 ENV)는 dev, stg, prd 중 하나이고 naming.env와 같아야 합니다 (config/<환경>/00-bootstrap.tfvars의 naming.env 확인)."
  }
}
