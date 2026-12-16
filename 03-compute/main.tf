############################################################
# 03-compute
#   EC2 유형 전체를 만듭니다 (state 하나).
#   - ec2-common : EC2 서브넷, 라우트, 공통 SG, 주말 중지 (1차 조합)
#   - ec2-was, ec2-webide : 서버, 개별 SG, IAM, ALB (2차 조합, 용도별)
#   EKS 관리 서버(eksadm)는 04-eks가 만듦 (2026-12-04 이동: EC2 없이 EKS만 만들 수 있게)
#   읽는 값: /iac/<site>/01-network/*, /iac/<site>/02-shared/shared (인증서)
#   결과는 /iac/<site>/03-compute/ec2 에 남깁니다 (다음 단계가 읽음).
############################################################

locals {
  network_bundles = ["base", "subnets", "routing", "endpoints", "dns"]
}

# 민감 정보가 아닌 String 파라미터라 insecure_value로 읽습니다.
# (value는 항상 sensitive로 표시되어 for_each 등에 쓸 수 없음)
data "aws_ssm_parameter" "network" {
  for_each = toset(local.network_bundles)
  name     = "/iac/${var.site}/01-network/${each.key}"
}

# 02-shared 값 (사이트 인증서, 알림 토픽)
data "aws_ssm_parameter" "shared" {
  name = "/iac/${var.site}/02-shared/shared"
}

# 00-bootstrap 계정 CMK (logs 키: 로그 그룹 암호화)
data "aws_ssm_parameter" "bootstrap_kms" {
  name = "/iac/_account/00-bootstrap/kms"
}

# String 파라미터라 insecure_value로 읽습니다 (value는 항상 sensitive)
data "aws_ssm_parameter" "bootstrap_logs" {
  count = var.central_log_bucket_arn == null ? 1 : 0
  name  = "/iac/_account/00-bootstrap/logs"
}

locals {
  network = { for k, p in data.aws_ssm_parameter.network : k => jsondecode(p.insecure_value) }
  shared  = jsondecode(data.aws_ssm_parameter.shared.insecure_value)
  # EBS 키를 직접 지정 (계정 EBS 기본 키에 기대지 않음: deploy_mode with_cicd면 기본 키는 cicd 00-bootstrap 것, 2026-12-15)
  ebs_kms_key = try(jsondecode(data.aws_ssm_parameter.bootstrap_kms.insecure_value).key_arns.ebs, null)

  # 02-shared에 실제로 있는 백업 플랜 (backup_plans 입력 검사용). 백업을 끈 사이트는 빈 목록
  backup_plans_known   = keys(try(local.shared.backup_tag_keys, {}))
  backup_plans_unknown = distinct([for p in flatten([for s in [var.was, var.webide] : s.enabled ? s.backup_plans : []]) : p if !contains(local.backup_plans_known, p)])

  # EBS 자동 증설·주말 중지 대상이 하나라도 있는지 (켜진 용도만). Lambda는 02-shared (ec2-ops)
  ebs_auto_grow = anytrue([
    for p in [var.was, var.webide] : p.enabled && (p.root_auto_grow != null || anytrue([for v in p.ebs_volumes : v.auto_grow != null]))
  ])
  weekend_stop_any = anytrue([for p in [var.was, var.webide] : p.enabled && p.weekend_stop_enable])
  # 02-shared 계약의 EC2 운영 Lambda (예전 02-shared 계약에는 없음 → 꺼짐)
  ebs_grow        = try(local.shared.ebs_grow, { enabled = false, lambda_arn = null, tag_key = "EBS_AUTO_GROW", alarm_mark = "-ebsgrow-" })
  weekend_stop_on = try(local.shared.weekend_stop.enabled, false)

  # ALB 접근·연결 로그 버킷 이름 (로그는 항상 구성: 끄는 옵션 없음)
  access_log_bucket = (
    var.central_log_bucket_arn != null ? element(split(":::", var.central_log_bucket_arn), 1) :
    jsondecode(data.aws_ssm_parameter.bootstrap_logs[0].insecure_value).bucket
  )
}

############################################################
# EC2
############################################################
module "ec2_common" {
  source      = "../deployment/ec2-common"
  environment = var.environment # CSV 환경별 파일 (<이름>.<환경>.csv)

  network = local.network

  # EC2 서브넷: 태그 Use-ec2 서브넷 → 없으면 배치 규칙(v1)·내부 대역 고정 칸에 자기 서브넷. 접근할 종류(서브넷 태그 Access-<종류>)는 자기 서브넷에만
  subnet_access = var.ec2_subnet_access

  # SSH 포트 (사이트 전체): 처음 만들 때 user_data로 적용, SG CSV 포트 칸의 ssh
  ssh_port = var.ssh_port
  # 운영 모드면 수행자 접근자 목록(project_adm, project_dev)을 EC2 접근자 SG에서 뺌
  operation = var.operation_mode == "enable"

  # 암호화: 로그 그룹은 00-bootstrap의 logs 키(또는 중앙 키). EC2 볼륨은 계정 EBS 기본 키(00-bootstrap ebs)
  logs_kms_key_arn = try(jsondecode(data.aws_ssm_parameter.bootstrap_kms.insecure_value).key_arns.logs, null)

  # EBS 자동 증설: 02-shared(ec2-ops) Lambda를 서버 볼륨 알람이 호출. 주말 중지는 02-shared Lambda가 태그로 찾음
  ebs_grow    = local.ebs_grow
  common_tags = var.common_tags
}

############################################################
# 같은 단계 SG 이름표: <용도>.<sg> → ID (sg_rules.csv의 sg:<용도>.<sg>)
#   SG는 규칙과 따로 먼저 만들어지므로 용도끼리 서로 참조해도 순환이 생기지 않음
#   켜지지 않은 용도는 이름표에 없음 → 참조하면 plan에서 막힘
############################################################
locals {
  purpose_sg_ids = merge(
    var.was.enabled ? { for k, v in module.ec2_was[0].sg_ids : "was.${k}" => v } : {},
    var.webide.enabled ? { for k, v in module.ec2_webide[0].sg_ids : "webide.${k}" => v } : {},
  )
}

module "ec2_was" {
  source      = "../deployment/ec2-was"
  environment = var.environment # CSV 환경별 파일 (<이름>.<환경>.csv)
  count       = var.was.enabled ? 1 : 0

  protect_volumes         = local.protect.ec2_volumes
  kms_key_id              = local.ebs_kms_key
  alb_deletion_protection = local.protect.alb

  common              = module.ec2_common.contract
  ami                 = var.was.ami
  instance_type       = var.was.instance_type
  root_volume_size    = var.was.root_volume_size
  root_auto_grow      = var.was.root_auto_grow
  backup_plans        = var.was.backup_plans
  key_pair_name       = var.was.key_pair_name
  project_access      = coalesce(var.was.project_access, false) # 비우면 루트 검사(project_access_check)가 막음
  ebs_volumes         = var.was.ebs_volumes
  weekend_stop_enable = var.was.weekend_stop_enable

  enable_alb          = var.was.enable_alb
  alb_internal        = var.was.alb_internal
  alb_certificate_arn = local.shared.certificate_arn
  alb_record_name     = var.was.alb_record_name
  access_log_bucket   = local.access_log_bucket
  app_port            = var.was.app_port
  health_check_path   = var.was.health_check_path
  autoscale           = var.was.autoscale

  # 같은 단계 다른 용도 SG (sg_rules.csv에서 sg:webide.app 등으로 참조)
  peer_sg_ids = { for k, v in local.purpose_sg_ids : k => v if !startswith(k, "was.") }

  common_tags = var.common_tags
}

module "ec2_webide" {
  source      = "../deployment/ec2-webide"
  environment = var.environment # CSV 환경별 파일 (<이름>.<환경>.csv)
  count       = var.webide.enabled ? 1 : 0

  protect_volumes         = local.protect.ec2_volumes
  kms_key_id              = local.ebs_kms_key
  alb_deletion_protection = local.protect.alb

  common              = module.ec2_common.contract
  ami                 = var.webide.ami
  instance_type       = var.webide.instance_type
  root_volume_size    = var.webide.root_volume_size
  root_auto_grow      = var.webide.root_auto_grow
  backup_plans        = var.webide.backup_plans
  key_pair_name       = var.webide.key_pair_name
  project_access      = coalesce(var.webide.project_access, false) # 비우면 루트 검사(project_access_check)가 막음
  ebs_volumes         = var.webide.ebs_volumes
  weekend_stop_enable = var.webide.weekend_stop_enable

  enable_alb          = var.webide.enable_alb
  alb_internal        = var.webide.alb_internal
  alb_certificate_arn = local.shared.certificate_arn
  alb_record_name     = var.webide.alb_record_name
  access_log_bucket   = local.access_log_bucket
  app_port            = var.webide.app_port
  health_check_path   = var.webide.health_check_path
  autoscale           = var.webide.autoscale

  # 같은 단계 다른 용도 SG (sg_rules.csv에서 sg:was.app 등으로 참조)
  peer_sg_ids = { for k, v in local.purpose_sg_ids : k => v if !startswith(k, "webide.") }

  common_tags = var.common_tags
}

############################################################
# 다음 단계로 넘길 값 (/iac/<site>/03-compute/ec2)
#   이 단계 SG 이름표와 서버 SG (다음 단계가 접근 허용에 씀)
############################################################
module "contract" {
  source = "../../aws-iac-terraform-module/module/management/aws-ssm-parameter-workload"

  path_prefix = "/iac/${var.site}/03-compute"
  description = "03-compute 묶음"
  parameters = {
    ec2 = {
      common_sg_id = module.ec2_common.common_sg_id
      # 이 단계에서 만든 SG 전체 (<용도>.<sg> → ID, 다음 단계가 참조할 때 사용)
      sg_ids = local.purpose_sg_ids
      app_sg_ids = merge(
        var.was.enabled ? { ec2_was = module.ec2_was[0].sg_id } : {},
        var.webide.enabled ? { ec2_webide = module.ec2_webide[0].sg_id } : {},
      )
    }
  }

  common_tags = var.common_tags
  site        = var.site
  stack       = "03-compute"
  key_target  = "contract"
}
