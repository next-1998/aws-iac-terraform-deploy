############################################################
# 기본 경보 (03-database db_alarms, 사이트 공통) — 인스턴스마다 (쓰기·읽기)
#   CPU 사용률, 여유 메모리, 연결 수(값을 정했을 때만). 저장 공간은 Aurora가 자동으로 늘려 경보 없음
#   이름: <np>-alm-rds<엔진 코드><DB 키><순번>-<지표>-01
############################################################
locals {
  alarm_cfg     = var.common.alarms
  alarm_targets = local.alarm_cfg.enabled ? { for k, i in local.instances : "rds${local.ed.code}${local.db_key}${trimprefix(i.identifier, "${local.instance_id}-")}" => k } : {} # 경보 이름 부분 → 인스턴스 키
  alarm_actions = local.alarm_cfg.topic_arn == null ? [] : [local.alarm_cfg.topic_arn]

  alarm_metrics = merge(
    {
      cpu    = { metric = "CPUUtilization", op = "GreaterThanOrEqualToThreshold", threshold = local.alarm_cfg.cpu_percent, desc = "CPU 사용률 ${local.alarm_cfg.cpu_percent}% 이상 15분" }
      memory = { metric = "FreeableMemory", op = "LessThanOrEqualToThreshold", threshold = local.alarm_cfg.freeable_memory_mb * 1048576, desc = "여유 메모리 ${local.alarm_cfg.freeable_memory_mb}MB 이하 15분" }
    },
    local.alarm_cfg.connections == null ? {} : {
      connections = { metric = "DatabaseConnections", op = "GreaterThanOrEqualToThreshold", threshold = local.alarm_cfg.connections, desc = "연결 수 ${local.alarm_cfg.connections} 이상 15분" }
    },
  )
}

module "alarm" {
  source = "../../../aws-iac-terraform-module/module/monitor_log/aws-cloudwatch-workload/metric-alarm"
  count  = length(local.alarm_targets) > 0 ? 1 : 0

  name = "${local.np}-alm-rds${local.ed.code}${local.db_key}"
  alarms = merge([
    for t, k in local.alarm_targets : {
      for m, a in local.alarm_metrics : "${local.np}-alm-${t}-${m}-01" => {
        description         = "${local.instances[k].identifier}: ${a.desc}"
        metrics             = { m1 = { namespace = "AWS/RDS", metric_name = a.metric, dimensions = { DBInstanceIdentifier = module.instance[k].identifier } } }
        expression          = "m1"
        comparison_operator = a.op
        threshold           = a.threshold
        period              = 300
        evaluation_periods  = 3
        datapoints_to_alarm = 3
        treat_missing_data  = "missing"
        alarm_actions       = local.alarm_actions
        ok_actions          = local.alarm_actions
      }
    }
  ]...)

  common_tags   = var.common_tags
  resource_tags = local.resource_tags
  site          = local.site
  stack         = var.name
  key_target    = local.key
}
