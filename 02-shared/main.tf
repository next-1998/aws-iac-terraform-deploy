############################################################
# 02-shared
#   여러 유형(03-compute, 03-database …)이 같이 쓰는 리소스만 만듭니다.
#   - 사이트 ACM 인증서 (<site>.<root_domain>, *.<site>.<root_domain>)
#   - SNS 알림 토픽 (alarm_emails가 있을 때)
#   - AWS Backup 볼트·플랜 (enable_backup, 대상은 리소스 태그 Backup = <플랜 이름>)
#   - EC2 운영 Lambda (deployment/ec2-ops, 2026-12-04 03-compute에서 이동): EBS 자동 증설(ebs_auto_grow), 주말 중지(ec2_weekend_stop)
#     서비스용 EC2(03-compute)와 EKS 관리 서버(04-eks)가 같이 씀. 01-network VPC endpoint 서브넷에서 실행
#   결과는 /iac/<site>/02-shared/shared 에 남깁니다. 03-compute 등이 읽으므로 먼저 apply합니다.
############################################################

locals {
  network_bundles = ["base", "dns", "subnets", "endpoints"]
  ops_enabled     = var.ebs_auto_grow.enabled || var.ec2_weekend_stop.enabled
}

# 민감 정보가 아닌 String 파라미터라 insecure_value로 읽습니다 (value는 항상 sensitive)
data "aws_ssm_parameter" "network" {
  for_each = toset(local.network_bundles)
  name     = "/iac/${var.site}/01-network/${each.key}"
}

# 00-bootstrap 계정 CMK (logs 키: EC2 운영 Lambda 로그 그룹). Lambda를 켤 때만 읽음
data "aws_ssm_parameter" "bootstrap_kms" {
  count = local.ops_enabled ? 1 : 0
  name  = "/iac/_account/00-bootstrap/kms"
}

locals {
  network = { for k, p in data.aws_ssm_parameter.network : k => jsondecode(p.insecure_value) }
}

module "shared_common" {
  source = "../deployment/shared-common"

  network              = local.network
  enable_certificate   = var.enable_certificate
  enable_alarm_topic   = length(var.alarm_emails) > 0
  central_kms_key_arns = var.central_kms_key_arns
  alarm_emails         = var.alarm_emails
  protect_kms_keys     = local.protect.kms_keys
  common_tags          = var.common_tags
}

############################################################
# EC2 운영 Lambda (EBS 자동 증설, 주말 중지). 01-network VPC endpoint 서브넷에서 실행
############################################################
module "ec2_ops" {
  source = "../deployment/ec2-ops"

  network          = local.network
  subnet_ids       = try(local.network.subnets.ids.vpce, {})
  logs_kms_key_arn = try(jsondecode(data.aws_ssm_parameter.bootstrap_kms[0].insecure_value).key_arns.logs, null)
  alarm_topic_arn  = module.shared_common.alarm_topic_arn
  ebs_auto_grow    = var.ebs_auto_grow
  weekend_stop     = var.ec2_weekend_stop
  common_tags      = var.common_tags
}

module "backup" {
  source = "../deployment/backup"
  count  = var.enable_backup ? 1 : 0

  site                 = var.site
  name_prefix          = local.network.base.name_prefix
  resource_tags        = local.network.base.resource_tags
  plans                = var.backup_plans
  vault_lock           = var.backup_vault_lock
  central_kms_key_arns = var.central_kms_key_arns
  protect              = local.protect.backups
  protect_kms_keys     = local.protect.kms_keys
  common_tags          = var.common_tags
}

############################################################
# 다음 단계로 넘길 값 (/iac/<site>/02-shared/<묶음>)
############################################################
module "contract" {
  source = "../../aws-iac-terraform-module/module/management/aws-ssm-parameter-workload"

  path_prefix = "/iac/${var.site}/02-shared"
  description = "02-shared 묶음 (03-compute, 03-database, 04-eks가 읽음)"
  parameters = {
    shared = {
      certificate_arn = module.shared_common.certificate_arn
      alarm_topic_arn = module.shared_common.alarm_topic_arn
      # 리소스에 붙일 백업 태그 (플랜 → 태그 키, 값은 "true". 예: daily → Backup-daily). 백업을 안 쓰면 {}
      backup_tag_keys = try(module.backup[0].contract.tag_keys, {})
      backup_plans    = try(keys(module.backup[0].contract.plans), [])
      backup_vault    = try(module.backup[0].contract.vault_name, null)
      # EC2 운영 Lambda (03-compute·04-eks 서버가 알람·태그로 씀): ebs_grow { enabled, lambda_arn, tag_key, alarm_mark }, weekend_stop { enabled, tag_key }
      ebs_grow     = module.ec2_ops.contract.ebs_grow
      weekend_stop = module.ec2_ops.contract.weekend_stop
    }
  }

  common_tags = var.common_tags
  site        = var.site
  stack       = "02-shared"
  key_target  = "contract"
}
