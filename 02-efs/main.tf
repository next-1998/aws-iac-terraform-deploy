############################################################
# 02-efs
#   EFS 유형 전체를 만듭니다 (state 하나).
#   - efs-common : EFS 키, 마운트 서브넷 (용도 태그 Use-efs 서브넷, 없으면 자기 서브넷), 접근 대역 조회 (태그 Access-efs)
#   - efs-core   : 파일 시스템, AZ별 마운트 대상, SG, 백업 태그 (efs 항목마다)
#   읽는 값: /iac/<site>/01-network/* 만 (02-shared와 같은 번호라 서로 읽지 않음)
#   결과는 /iac/<site>/02-efs/efs 에 남깁니다 (파일 시스템 ID, DNS, SG). 03-compute·04-eks가 읽음
#   처음 구축할 때는 03-compute(Access-efs 태그 서브넷)가 아직 없으므로, 03-compute 배포 뒤 02-efs를 한 번 더 apply해야 접근 허용이 들어감
############################################################

locals {
  network_bundles = ["base", "subnets", "routing", "endpoints"]
}

# 민감 정보가 아닌 String 파라미터라 insecure_value로 읽습니다.
data "aws_ssm_parameter" "network" {
  for_each = toset(local.network_bundles)
  name     = "/iac/${var.site}/01-network/${each.key}"
}

locals {
  network = { for k, p in data.aws_ssm_parameter.network : k => jsondecode(p.insecure_value) }
  any_efs = length(local.all_efs) > 0 # tfvars + src/efs.csv
}

module "efs_common" {
  source = "../deployment/efs-common"
  count  = local.any_efs ? 1 : 0

  network                = local.network
  placement              = var.efs_placement
  operation              = var.operation_mode == "enable" # 운영 모드면 operation = false 접근자 목록(project_adm, project_dev)을 SG에서 뺌
  central_kms_key_arns   = var.central_kms_key_arns
  kms_key_administrators = var.kms_key_administrators
  protect_kms_keys       = local.protect.kms_keys
  common_tags            = var.common_tags
}

module "efs" {
  source      = "../deployment/efs-core"
  environment = var.environment # CSV 환경별 파일 (<이름>.<환경>.csv)
  for_each    = local.all_efs   # tfvars + src/efs.csv

  common           = module.efs_common[0].contract
  name             = "efs-${each.key}"
  ia_days          = each.value.ia_days
  backup           = each.value.backup
  allowed_cidrs    = each.value.allowed_cidrs
  performance_mode = each.value.performance_mode
  throughput_mode  = each.value.throughput_mode
  project_access   = coalesce(each.value.project_access, false) # 비우면 루트 검사(project_access_check)가 막음
  common_tags      = var.common_tags
}

locals {
  efs_all = { for k, m in module.efs : k => m.efs }
}

module "contract" {
  source = "../../aws-iac-terraform-module/module/management/aws-ssm-parameter-workload"
  count  = local.any_efs ? 1 : 0

  path_prefix = "/iac/${var.site}/02-efs"
  description = "02-efs 묶음 (파일 시스템 ID, DNS, SG)"
  parameters = {
    efs = local.efs_all
  }

  common_tags = var.common_tags
  site        = var.site
  stack       = "02-efs"
  key_target  = "contract"
}

# 백업 플랜 이름 확인 (경고만): 02-shared는 같은 번호라 배포 순서에 묶지 않고, 있으면 daily 플랜이 있는지 봄
check "backup_plan_daily" {
  data "aws_ssm_parameter" "shared" {
    name = "/iac/${var.site}/02-shared/shared"
  }
  assert {
    condition     = !anytrue([for k, v in local.all_efs : v.backup]) || contains(keys(try(jsondecode(data.aws_ssm_parameter.shared.insecure_value).backup_tag_keys, {})), "daily")
    error_message = "backup = true인 EFS가 있는데 02-shared에 daily 백업 플랜이 없습니다 (또는 02-shared가 아직 없음). 태그만 붙고 백업되지 않을 수 있습니다."
  }
}
