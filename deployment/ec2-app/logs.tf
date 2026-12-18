############################################################
# CloudWatch Agent 로그 그룹 (껍데기를 미리 만듦, 용도의 서버가 같이 씀: 스트림 = 서버 ID)
#   이름: /<VPC 이름>/ec2/<np>-ec2-<용도>/<로그 이름>  (S3에도 같은 경로로 쌓임)
#   보관 log_retention_days, logs CMK로 암호화. Agent가 직접 만들지 않게 함 (만들면 보관 무기한)
############################################################
locals {
  log_prefix      = "/${local.base.vpc_name}/ec2/${local.service_group}"
  cwagent_enabled = var.enable_cloudwatch_agent && alltrue([for k in ["messages", "secure"] : contains(keys(var.agent_log_groups), k)])
}

module "agent_log" {
  source   = "../../../aws-iac-terraform-module/module/monitor_log/aws-cloudwatch-workload/loggroup"
  for_each = var.agent_log_groups

  name              = "${local.log_prefix}/${each.key}"
  retention_in_days = var.log_retention_days
  kms_key_id        = try(var.common.logs_kms_key_arn, null)

  common_tags   = var.common_tags
  resource_tags = local.resource_tags
  site          = local.site
  stack         = local.name
  key_target    = "${local.key}_${replace(each.key, "-", "_")}"
}

############################################################
# CloudWatch Agent 설치·설정 (SSM 연결로 src/cwagent_setup.sh, 용도마다 하나)
#   고정 서버만이면 서버 ID로, 자동 확장이면 태그 ServiceGroup으로 지정 (나중에 뜨는 확장 서버도 자동 적용)
#   서버가 바뀌거나 스크립트가 바뀌면 다시 실행
############################################################
locals {
  # 자동 증설 디스크 지표를 보낼 서버와 경로 (<서버 ID>=<경로 …>, 고정 서버만)
  disk_map = [
    for sk in sort(distinct([for t in values(local.grow_targets) : t.server])) :
    "${module.ec2[sk].ec2_instance.id}=${join(" ", sort(distinct([for t in values(local.grow_targets) : t.path if t.server == sk])))}"
  ]
}

module "cwagent" {
  source = "../../../aws-iac-terraform-module/module/management/aws-ssm-association-workload"

  associations = local.cwagent_enabled ? {
    "${local.np}-ssa-${local.p}cwagent-01" = {
      instance_ids = local.autoscale ? [] : [for k in sort(keys(local.servers)) : module.ec2[k].ec2_instance.id]
      target_tag   = local.autoscale ? { key = "ServiceGroup", values = [local.service_group] } : null
      parameters = {
        commands = join("\n", [
          "MSG_GROUP='${module.agent_log["messages"].name}'",
          "SEC_GROUP='${module.agent_log["secure"].name}'",
          # 자동 확장 기준 지표 (CPU·메모리). 확장을 쓰지 않으면 비움
          "METRIC_GROUP='${local.autoscale ? local.service_group : ""}'",
          # EBS 자동 증설 기준 지표 (서버마다 대상 경로). 없으면 비움
          "DISK_MAP='${join("\n", local.disk_map)}'",
          file("${path.module}/src/cwagent_setup.sh"),
        ])
      }
      schedule_expression = var.cloudwatch_agent_schedule
      # 최초 이미지를 만들 때는 Agent 설치가 끝난 뒤 찍히도록 성공까지 대기
      wait_for_success_seconds = local.make_image ? 1800 : null
    }
  } : {}
}
