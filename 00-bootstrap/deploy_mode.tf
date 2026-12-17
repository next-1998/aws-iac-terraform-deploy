############################################################
# 배포 방식 (deploy_mode) — 사용자 결정 2026-12-15
#   standalone : CI/CD 없이 작업자 PC에서 모든 단계 실행 (기본, 이전 동작과 같음)
#   with_cicd  : 한 계정에 CI/CD(cicd repo: GitLab·Runner)와 사이트를 같이 둠
#                → 계정·리전 기본값(EBS·IMDS·S3 계정 퍼블릭 차단·Backup 리전 설정)과 CloudTrail·RDSOSMetrics·CloudWatch Logs 계정 구독은
#                  cicd repo 00-bootstrap이 관리하므로 여기서는 건너뜀 (두 state가 같은 설정을 다투지 않게)
#                → 같은 계정 Runner가 assume할 실행 역할을 만듦
#   service    : DevOps 계정의 CI/CD가 이 서비스 계정을 배포 (계정 분리)
#                → 계정 기본값은 여기서 관리, DevOps 계정 Runner가 assume할 실행 역할을 만듦
#   Control Tower는 이 값에 넣지 않음 (구성할 때 따로 설계: deploy 구조가 바뀔 수 있음)
#
#   항목별 값(manage_*, cloudtrail.enabled)을 주면 방식 기본값보다 우선합니다 (비우면 방식을 따름).
#   어느 방식이든 사이트 00-bootstrap은 작업자 PC에서 실행합니다 (state 버킷을 이 단계가 만듦). 01부터는 방식에 따라 PC 또는 Runner
############################################################
variable "deploy_mode" {
  description = "배포 방식: standalone(CI/CD 없음, 기본) | with_cicd(한 계정에 CI/CD 포함) | service(DevOps 계정 CI/CD가 배포)"
  type        = string
  default     = "standalone"
  nullable    = false

  validation {
    condition     = contains(["standalone", "with_cicd", "service"], var.deploy_mode)
    error_message = "deploy_mode는 standalone, with_cicd, service 중 하나여야 합니다."
  }
}

variable "cicd_runner" {
  description = <<-EOT
    실행 역할을 assume할 GitLab Runner (deploy_mode가 with_cicd·service일 때)
      account_id   : Runner가 있는 계정. service는 필수(DevOps 계정), with_cicd는 비우면 이 계정
      role_pattern : Runner 역할 이름 패턴 (cicd repo 03-runner: <접두어>-role-runner-01). 신뢰 정책 조건 aws:PrincipalArn에 씀
                     역할 ARN을 직접 쓰지 않는 이유: Runner를 다시 만들면 역할 내부 ID가 바뀌어 직접 지정한 신뢰가 깨짐
      policy_arns  : 실행 역할 권한. 기본 AdministratorAccess (이 계정의 모든 단계가 IAM·EKS 등을 만듦). 사이트 보안 기준에 맞게 줄임
      max_session_duration : 초. 파이프라인 job이 assume한 자격 증명 유효 시간 상한 (기본 1시간)
    만든 역할 ARN(출력 exec_role)을 cicd repo 03-runner execution_role.arns, 파이프라인 config/accounts.csv role_name(역할 이름),
    04-eks eks_cluster.admin_role_arns(06·07을 Runner에서 실행할 때)에 넣습니다.
  EOT
  type = object({
    account_id           = optional(string)
    role_pattern         = optional(string, "*-role-runner-01")
    policy_arns          = optional(map(string), { admin = "arn:aws:iam::aws:policy/AdministratorAccess" })
    max_session_duration = optional(number, 3600)
  })
  default  = {}
  nullable = false

  validation {
    condition     = var.deploy_mode != "service" || var.cicd_runner.account_id != null
    error_message = "deploy_mode = \"service\"면 cicd_runner.account_id(DevOps 계정 ID)를 넣어야 합니다."
  }
  validation {
    condition     = var.cicd_runner.account_id == null || can(regex("^[0-9]{12}$", var.cicd_runner.account_id))
    error_message = "cicd_runner.account_id는 12자리 계정 ID여야 합니다."
  }
  validation {
    condition     = var.cicd_runner.max_session_duration >= 3600 && var.cicd_runner.max_session_duration <= 43200
    error_message = "cicd_runner.max_session_duration은 3600~43200초여야 합니다."
  }
}

locals {
  with_cicd = var.deploy_mode == "with_cicd"

  # 항목별: 값이 있으면 그 값, 없으면 방식 기본값 (with_cicd만 건너뜀)
  manage = {
    ebs_encryption_default = coalesce(var.manage_ebs_encryption_default, !local.with_cicd)
    imds_defaults          = coalesce(var.manage_imds_defaults, !local.with_cicd)
    s3_account_pab         = coalesce(var.manage_s3_account_public_access_block, !local.with_cicd)
    backup_region_settings = coalesce(var.manage_backup_region_settings, !local.with_cicd)
    rds_os_metrics_log     = coalesce(var.manage_rds_os_metrics_log_group, !local.with_cicd)
    cloudtrail             = coalesce(var.cloudtrail.enabled, !local.with_cicd)
    log_subscription       = coalesce(var.enable_log_subscription, !local.with_cicd) # CloudWatch Logs 계정 구독 (cloudwatch_logs.tf)
  }

  exec_role_on      = contains(["with_cicd", "service"], var.deploy_mode)
  runner_account_id = coalesce(var.cicd_runner.account_id, local.account_id)
  exec_role_name    = "${local.name_prefix}-role-terraform-01"

  # Parameter Store /iac/_account/00-bootstrap/deploy (04-eks가 읽음: DNS 전달 값을 DevOps 계정에 공유할지)
  deploy_info = {
    mode              = var.deploy_mode
    runner_account_id = local.exec_role_on ? local.runner_account_id : null # standalone은 null
  }
}

# 실행 역할: Runner 역할(이름 패턴)만 assume 허용
module "exec_role" {
  source = "../../aws-iac-terraform-module/module/security/aws-iam-workload/role"
  count  = local.exec_role_on ? 1 : 0

  name                 = local.exec_role_name
  description          = "Terraform execution role assumed by GitLab Runner (${var.deploy_mode})"
  max_session_duration = var.cicd_runner.max_session_duration
  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Sid       = "GitLabRunner"
      Effect    = "Allow"
      Principal = { AWS = "arn:${data.aws_partition.current.partition}:iam::${local.runner_account_id}:root" }
      Action    = "sts:AssumeRole"
      Condition = { ArnLike = { "aws:PrincipalArn" = "arn:${data.aws_partition.current.partition}:iam::${local.runner_account_id}:role/${var.cicd_runner.role_pattern}" } }
    }]
  })

  common_tags = var.common_tags
  site        = local.tag.site
  stack       = local.tag.stack
  key_target  = "terraform"
}

module "exec_role_policy" {
  source = "../../aws-iac-terraform-module/module/security/aws-iam-workload/role-policy-attachment"
  count  = local.exec_role_on ? 1 : 0

  role_name   = module.exec_role[0].name
  policy_arns = var.cicd_runner.policy_arns
}

output "deploy_mode" {
  description = "배포 방식과 이 단계가 관리하는 계정 단위 항목, 실행 역할 (with_cicd·service)"
  value = {
    mode      = var.deploy_mode
    manages   = local.manage
    exec_role = local.exec_role_on ? { arn = module.exec_role[0].arn, trusted = "arn:${data.aws_partition.current.partition}:iam::${local.runner_account_id}:role/${var.cicd_runner.role_pattern}" } : null
  }
}
