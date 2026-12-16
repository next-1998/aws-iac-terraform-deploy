############################################################
# 03-cache
#   캐시 유형 전체를 만듭니다 (state 하나). ElastiCache Valkey / Redis
#   - cache-common : 캐시 키, 캐시 서브넷 (용도 태그 Use-cache 서브넷, 없으면 내부 대역 cache 칸), 서브넷 그룹, 접근 대역 조회 (태그 Access-cache)
#   - cache-core   : 복제 그룹, SG, 파라미터 그룹, 로그 그룹, 경보 (cache 항목마다)
#   읽는 값: /iac/<site>/01-network/*, /iac/<site>/02-shared/shared (알림 토픽), /iac/_account/00-bootstrap/kms (logs 키)
#   03-compute·03-database와 같은 번호라 서로 읽지 않음 (병렬 가능)
#   결과는 /iac/<site>/03-cache/cache 에 남깁니다 (주소, 포트, SG. AUTH 토큰 값은 넣지 않음)
############################################################

locals {
  network_bundles = ["base", "subnets", "routing", "endpoints"]
}

# 민감 정보가 아닌 String 파라미터라 insecure_value로 읽습니다.
data "aws_ssm_parameter" "network" {
  for_each = toset(local.network_bundles)
  name     = "/iac/${var.site}/01-network/${each.key}"
}

data "aws_ssm_parameter" "shared" {
  name = "/iac/${var.site}/02-shared/shared"
}

data "aws_ssm_parameter" "bootstrap_kms" {
  name = "/iac/_account/00-bootstrap/kms"
}

locals {
  network          = { for k, p in data.aws_ssm_parameter.network : k => jsondecode(p.insecure_value) }
  any_cache        = length(local.all_cache) > 0 # tfvars + src/caches.csv
  logs_kms_key_arn = try(jsondecode(data.aws_ssm_parameter.bootstrap_kms.insecure_value).key_arns.logs, null)
  alarm_topic_arn  = try(jsondecode(data.aws_ssm_parameter.shared.insecure_value).alarm_topic_arn, null)
}

module "cache_common" {
  source = "../deployment/cache-common"
  count  = local.any_cache ? 1 : 0

  network                = local.network
  placement              = var.cache_placement
  operation              = var.operation_mode == "enable" # 운영 모드면 operation = false 접근자 목록(project_adm, project_dev)을 SG에서 뺌
  windows                = var.cache_windows
  alarms                 = merge(var.cache_alarms, { topic_arn = local.alarm_topic_arn })
  central_kms_key_arns   = var.central_kms_key_arns
  kms_key_administrators = var.kms_key_administrators
  protect_kms_keys       = local.protect.kms_keys
  common_tags            = var.common_tags
}

module "cache" {
  source      = "../deployment/cache-core"
  environment = var.environment # CSV 환경별 파일 (<이름>.<환경>.csv)
  for_each    = local.all_cache # tfvars + src/caches.csv

  common         = module.cache_common[0].contract
  name           = "cache-${each.key}"
  engine         = each.value.engine
  engine_version = coalesce(each.value.engine_version, each.value.engine == "valkey" ? "8.1" : "7.1")
  node_type      = each.value.node_type
  port           = each.value.port
  # 복제본: 값을 정하지 않으면 운영 모드(operation_mode = "enable")일 때 1개 (자동 장애 조치 + Multi-AZ), 아니면 0
  replicas                   = coalesce(each.value.replicas, var.operation_mode == "enable" ? 1 : 0)
  parameters                 = each.value.parameters
  backup                     = each.value.backup
  backup_retention_days      = each.value.backup_retention_days
  snapshot_name              = each.value.snapshot_name
  allowed_cidrs              = each.value.allowed_cidrs
  protect                    = local.protect.cache
  auto_minor_version_upgrade = each.value.auto_minor_version_upgrade
  apply_immediately          = each.value.apply_immediately
  log_retention_days         = each.value.log_retention_days
  project_access             = coalesce(each.value.project_access, false) # 비우면 루트 검사(project_access_check)가 막음
  logs_kms_key_arn           = local.logs_kms_key_arn
  common_tags                = var.common_tags
}

locals {
  cache_all = { for k, m in module.cache : k => m.cache }
}

module "contract" {
  source = "../../aws-iac-terraform-module/module/management/aws-ssm-parameter-workload"
  count  = local.any_cache ? 1 : 0

  path_prefix = "/iac/${var.site}/03-cache"
  description = "03-cache 묶음 (주소, 포트, SG. AUTH 토큰 값은 없음)"
  parameters = {
    cache = local.cache_all
  }

  common_tags = var.common_tags
  site        = var.site
  stack       = "03-cache"
  key_target  = "contract"
}
