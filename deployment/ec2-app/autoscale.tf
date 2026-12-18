############################################################
# 자동 확장 (purposes.csv autoscale_max가 있는 용도만)
#   고정 서버(servers)는 그대로 두고 확장 서버를 ASG로 늘리고 줄임 (0 ~ max_extra). 같은 SG·IAM·ALB 대상 그룹
#   이미지: autoscale_ami가 있으면 그것, 없으면 첫 서버(no가 가장 작은 서버)로 최초 이미지를 한 번만 만듦
#           (데이터 볼륨 포함, 마운트·Agent 설치 성공 뒤. 이후 이미지는 Terraform 밖에서 만들어 autoscale_ami로)
#   확장 기준: CPU·메모리 그룹 평균 (고정 + 확장, Agent가 ServiceGroup 차원으로 보냄)
#              하나라도 scale_out(%) 초과 5분 → +1 / 둘 다 scale_in(%) 미만 15분 → -1
#   확장 서버 주말 중지는 1차 범위에서 뺌 (2026-12-18)
############################################################
locals {
  autoscale    = var.autoscale != null
  make_image   = local.autoscale && try(var.autoscale.ami, null) == null
  image_server = local.autoscale ? tostring(var.autoscale.first_server) : null
}

module "initial_image" {
  source = "../../../aws-iac-terraform-module/module/computing/aws-ami-workload/from-instance"
  count  = local.make_image ? 1 : 0

  name        = "${local.np}-ami-${local.p}-01"
  description = "initial image of ${local.service_group} for autoscaling (created once by Terraform)"
  # 마운트·Agent 설치 SSM 연결이 성공한 뒤에 찍히도록 그 결과를 참조 (값은 첫 서버 ID)
  source_instance_id = length(merge(module.volume_mount.association_ids, module.cwagent.association_ids)) >= 0 ? module.ec2[local.image_server].ec2_instance.id : null
  reboot             = var.autoscale.image_reboot
  prevent_destroy    = var.protect_volumes

  common_tags   = var.common_tags
  resource_tags = local.resource_tags
  site          = local.site
  stack         = local.name
  key_target    = "${local.key}_initial"
}

locals {
  asg_ami = local.autoscale ? coalesce(var.autoscale.ami, one(module.initial_image[*].id)) : null
}

# 이미지의 디스크 구성. Launch Template에서 "종료 시 삭제" + 암호화로 덮어쓰기 위해 읽음
data "aws_ami" "asg" {
  count = local.autoscale ? 1 : 0

  filter {
    name   = "image-id"
    values = [local.asg_ami]
  }
}

module "asg_lt" {
  source = "../../../aws-iac-terraform-module/module/computing/aws-lt-workload/launch-template"
  count  = local.autoscale ? 1 : 0

  name                      = "${local.np}-lt-${local.p}-01"
  description               = "${local.service_group} autoscale servers"
  image_id                  = local.asg_ami
  instance_type             = var.autoscale.instance_type
  iam_instance_profile_name = module.instance_profile.name
  key_name                  = try(data.aws_key_pair.this[local.servers[local.image_server].key_pair_name].key_name, null)
  vpc_security_group_ids    = local.server_sg_ids
  user_data                 = local.user_data == null ? null : base64encode(local.user_data)
  instance_name             = "${local.np}-ec2-${local.p}-asg"

  block_device_mappings = [
    for b in data.aws_ami.asg[0].block_device_mappings : {
      device_name           = b.device_name
      encrypted             = true
      kms_key_id            = var.kms_key_id
      delete_on_termination = true
    } if length(b.ebs) > 0
  ]

  common_tags = var.common_tags
  # 확장 서버: Agent 설치 대상(ServiceGroup), Lambda 주말 중지 대상 아님 (ASG가 교체해 버리므로)
  resource_tags = merge(local.resource_tags, {
    ServiceGroup        = local.service_group
    WEEKEND_STOP_ENABLE = "false"
  })
  site       = local.site
  stack      = local.name
  key_target = "${local.key}_asg"
}

module "asg" {
  source = "../../../aws-iac-terraform-module/module/computing/aws-asg-workload/asg"
  count  = local.autoscale ? 1 : 0

  name                = "${local.np}-asg-${local.p}-01"
  min_size            = 0
  max_size            = var.autoscale.max_extra
  desired_capacity    = 0
  vpc_zone_identifier = values(local.subnet_ids) # 이 용도 서브넷의 모든 AZ
  health_check_type   = local.alb_on ? "ELB" : "EC2"

  launch_template_id      = module.asg_lt[0].id
  launch_template_version = module.asg_lt[0].latest_version # 버전이 바뀌면 순차 교체

  termination_policies = ["NewestInstance"]
  suspended_processes  = ["AZRebalance"]

  instance_refresh_min_healthy_percentage = var.autoscale.refresh_min_healthy_percentage
  instance_refresh_triggers               = []

  common_tags   = var.common_tags
  resource_tags = local.resource_tags
  site          = local.site
  stack         = local.name
  key_target    = "${local.key}_asg"
}

module "asg_tg" {
  source = "../../../aws-iac-terraform-module/module/computing/aws-asg-workload/attachment"
  count  = local.autoscale && local.alb_on ? 1 : 0

  autoscaling_group_name = module.asg[0].name
  lb_target_group_arn    = local.tg_arn
}

module "asg_policy" {
  source = "../../../aws-iac-terraform-module/module/computing/aws-asg-workload/policy"
  count  = local.autoscale ? 1 : 0

  autoscaling_group_name = module.asg[0].name
  policies = {
    "${local.np}-asg-pol-${local.p}out-01" = { adjustment = 1 }
    "${local.np}-asg-pol-${local.p}in-01"  = { adjustment = -1 }
  }
}

locals {
  scale_metrics = {
    cpu = { namespace = "CWAgent", metric_name = "cpu_usage_active", dimensions = { ServiceGroup = local.service_group, cpu = "cpu-total" } }
    mem = { namespace = "CWAgent", metric_name = "mem_used_percent", dimensions = { ServiceGroup = local.service_group } }
  }
}

module "asg_alarm" {
  source = "../../../aws-iac-terraform-module/module/monitor_log/aws-cloudwatch-workload/metric-alarm"
  count  = local.autoscale ? 1 : 0

  name = "${local.np}-alm-${local.p}-scaling"
  alarms = {
    "${local.np}-alm-${local.p}-cpumemhigh-01" = {
      description         = "CPU or memory above ${var.autoscale.scale_out}% for 5 minutes -> add 1 server"
      metrics             = local.scale_metrics
      expression          = "MAX([cpu, mem])"
      label               = "max(cpu, mem) %"
      comparison_operator = "GreaterThanThreshold"
      threshold           = var.autoscale.scale_out
      evaluation_periods  = 5
      treat_missing_data  = "notBreaching"
      alarm_actions       = [module.asg_policy[0].arns["${local.np}-asg-pol-${local.p}out-01"]]
    }
    "${local.np}-alm-${local.p}-cpumemlow-01" = {
      description         = "CPU and memory below ${var.autoscale.scale_in}% for 15 minutes -> remove 1 server"
      metrics             = local.scale_metrics
      expression          = "MAX([cpu, mem])"
      label               = "max(cpu, mem) %"
      comparison_operator = "LessThanThreshold"
      threshold           = var.autoscale.scale_in
      evaluation_periods  = 15
      treat_missing_data  = "notBreaching"
      alarm_actions       = [module.asg_policy[0].arns["${local.np}-asg-pol-${local.p}in-01"]]
    }
  }

  common_tags   = var.common_tags
  resource_tags = local.resource_tags
  site          = local.site
  stack         = local.name
  key_target    = "${local.key}_scaling"
}
