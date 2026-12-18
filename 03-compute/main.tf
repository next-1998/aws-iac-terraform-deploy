############################################################
# 03-compute
#   EC2 유형 전체를 만듭니다 (state 하나).
#   - ec2-common : EC2 서브넷, 라우트, 공통 SG, 용도별 SG (1차 조합)
#   - ec2-app    : 용도마다 하나 (서버·디스크·SG 규칙·IAM·ALB·자동 확장). 용도·서버는 src/*.csv 또는 tfvars (inputs.tf)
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
  backup_plans_unknown = distinct([for p in flatten([for a in values(local.apps) : [for s in values(a.servers) : s.backup_plans]]) : p if !contains(local.backup_plans_known, p)])

  # EBS 자동 증설·주말 중지 대상이 하나라도 있는지 (켜진 용도만). Lambda는 02-shared (ec2-ops)
  ebs_auto_grow    = anytrue(flatten([for a in values(local.apps) : concat([for s in values(a.servers) : s.root_auto_grow != null], [for v in values(a.volumes) : v.auto_grow != null])]))
  weekend_stop_any = anytrue(flatten([for a in values(local.apps) : [for s in values(a.servers) : s.weekend_stop]]))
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
# EC2 공통: 서브넷, 공통 SG(서버 관리 접근), 용도별 SG(규칙 없이 먼저: 용도끼리 서로 참조해도 순환 없음)
############################################################
module "ec2_common" {
  source      = "../deployment/ec2-common"
  environment = var.environment # CSV 환경별 파일 (<이름>.<환경>.csv)

  network = local.network

  # EC2 서브넷: 태그 Use-ec2 서브넷 → 없으면 배치 규칙(v1)·내부 대역 고정 칸에 자기 서브넷 (용도별 Use-ec2-<용도>는 ec2-app이 먼저 찾음)
  subnet_access = var.ec2_subnet_access

  # SSH 포트 (사이트 전체): 처음 만들 때 user_data로 적용, SG CSV 포트 칸의 ssh
  ssh_port = var.ssh_port
  # 수행사 SSH (사이트 스위치). 운영 모드면 수행사 목록(project_adm, project_dev)이 빠짐
  project_access = var.project_access
  operation      = var.operation_mode == "enable"
  # 용도별 SG (app, alb, acc)
  purpose_sgs   = local.purpose_sgs
  sg_rule_limit = var.sg_rule_limit

  logs_kms_key_arn = try(jsondecode(data.aws_ssm_parameter.bootstrap_kms.insecure_value).key_arns.logs, null)

  # EBS 자동 증설: 02-shared(ec2-ops) Lambda를 서버 볼륨 알람이 호출. 주말 중지는 02-shared Lambda가 태그로 찾음
  ebs_grow    = local.ebs_grow
  common_tags = var.common_tags
}

############################################################
# 용도마다 ec2-app 하나 (servers에 적은 용도)
############################################################
module "ec2_app" {
  source   = "../deployment/ec2-app"
  for_each = local.apps

  common      = module.ec2_common.contract
  purpose     = each.key
  servers     = each.value.servers
  volumes     = each.value.volumes
  alb         = each.value.alb
  autoscale   = each.value.autoscale
  policy_arns = each.value.policy_arns

  sg_rules        = [for r in lookup(local.sg_rows_by, each.key, []) : { for k, v in r : k => v if k != "purpose" }]
  sg_rules_source = local.ec2_sources.sg_rules

  kms_key_id              = local.ebs_kms_key
  protect_volumes         = local.protect.ec2_volumes
  alb_deletion_protection = local.protect.alb
  alb_certificate_arn     = local.shared.certificate_arn
  access_log_bucket       = local.access_log_bucket

  auto_grow                 = var.auto_grow
  log_retention_days        = var.log_retention_days
  enable_cloudwatch_agent   = var.enable_cloudwatch_agent
  cloudwatch_agent_schedule = var.cloudwatch_agent_schedule
  sg_rule_limit             = var.sg_rule_limit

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
      # 이 단계에서 만든 용도 SG 전체 (<용도>.<app|acc|alb> → ID)
      sg_ids = module.ec2_common.contract.purpose_sg_ids
      # 용도 서버 SG (ec2_<용도> → ID)
      app_sg_ids = { for p, m in module.ec2_app : "ec2_${p}" => m.sg_ids.app }
    }
  }

  common_tags = var.common_tags
  site        = var.site
  stack       = "03-compute"
  key_target  = "contract"
}
