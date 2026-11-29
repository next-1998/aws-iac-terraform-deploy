############################################################
# 기본 경보 (03-cache cache_alarms, 사이트 공통) — 노드마다 (원본·복제본)
#   엔진 CPU, 메모리 사용률, 축출(evictions), 연결 수(값을 정했을 때만)
#   노드 ID는 AWS가 <복제 그룹 ID>-001, -002 … 로 정함
#   이름: <np>-alm-cache<키><노드 순번>-<지표>-01
############################################################
locals {
  alarm_cfg     = var.common.alarms
  alarm_nodes   = local.alarm_cfg.enabled ? { for n in range(1, var.replicas + 2) : format("%03d", n) => format("%s-%03d", local.id, n) } : {}
  alarm_actions = local.alarm_cfg.topic_arn == null ? [] : [local.alarm_cfg.topic_arn]

  alarm_metrics = merge(
    {
      cpu       = { metric = "EngineCPUUtilization", stat = "Average", op = "GreaterThanOrEqualToThreshold", threshold = local.alarm_cfg.engine_cpu_percent, desc = "엔진 CPU ${local.alarm_cfg.engine_cpu_percent}% 이상 15분" }
      memory    = { metric = "DatabaseMemoryUsagePercentage", stat = "Average", op = "GreaterThanOrEqualToThreshold", threshold = local.alarm_cfg.memory_percent, desc = "메모리 사용률 ${local.alarm_cfg.memory_percent}% 이상 15분" }
      evictions = { metric = "Evictions", stat = "Sum", op = "GreaterThanOrEqualToThreshold", threshold = local.alarm_cfg.evictions, desc = "축출(메모리 부족으로 키 삭제)이 5분에 ${local.alarm_cfg.evictions}개 이상, 15분 계속" }
    },
    local.alarm_cfg.connections == null ? {} : {
      connections = { metric = "CurrConnections", stat = "Average", op = "GreaterThanOrEqualToThreshold", threshold = local.alarm_cfg.connections, desc = "연결 수 ${local.alarm_cfg.connections} 이상 15분" }
    },
  )
}

module "alarm" {
  source = "../../../aws-iac-terraform-module/module/monitor_log/aws-cloudwatch-workload/metric-alarm"
  count  = length(local.alarm_nodes) > 0 ? 1 : 0

  name = "${local.np}-alm-cache${local.cache_key}"
  alarms = merge([
    for n, node in local.alarm_nodes : {
      for m, a in local.alarm_metrics : "${local.np}-alm-cache${local.cache_key}${n}-${m}-01" => {
        description         = "${node}: ${a.desc}"
        metrics             = { m1 = { namespace = "AWS/ElastiCache", metric_name = a.metric, stat = a.stat, dimensions = { CacheClusterId = node } } }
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
