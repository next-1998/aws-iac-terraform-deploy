output "servers" {
  description = "고정 서버 (no → 이름, ID, IP, AZ, SG)"
  value = {
    for k, s in local.servers : k => {
      name       = "${local.np}-ec2-${local.p}-${s.nn}-${s.az_s}"
      id         = module.ec2[k].ec2_instance.id
      private_ip = module.ec2[k].ec2_instance.private_ip
      az         = s.az_name
      sg_ids     = module.ec2[k].ec2_instance.vpc_security_group_ids
      key_pair   = s.key_pair_name
    }
  }

  precondition {
    condition     = length(local.servers_without_subnet) == 0
    error_message = "서버 AZ에 EC2 서브넷이 없습니다: ${join(", ", local.servers_without_subnet)}. 서브넷이 있는 AZ: ${join(", ", [for az in keys(local.subnet_ids) : local.base.az_short[az]])}"
  }
}

output "subnet" {
  description = "서버 서브넷 출처 (purpose = 태그 Use-ec2-<용도>, common = ec2-common: Use-ec2 또는 자기 서브넷)"
  value = {
    source = local.purpose_subnet ? "purpose" : "common"
    ids    = local.subnet_ids
  }
}

output "sg_ids" {
  description = "이 용도 SG (app, acc, alb → ID)"
  value       = local.sg_ids
}

output "role_arn" {
  value = module.role.arn
}

output "alb" {
  description = "ALB (없으면 null)"
  value = local.alb_on ? {
    arn              = module.alb[0].elb.arn
    dns_name         = module.alb[0].elb.dns_name
    zone_id          = module.alb[0].elb.zone_id
    target_group_arn = local.tg_arn
    record_name      = local.record_name
    targets          = sort(keys(module.alb_tg_attachment[0].ids))
  } : null

  precondition {
    condition     = !local.alb_on || length(compact(local.alb_subnet_ids)) >= 2
    error_message = "ALB(${local.p})는 AZ 2개 이상의 서브넷이 필요합니다. 현재 ${length(compact(local.alb_subnet_ids))}개 (01-network az_count 2 이상, 외부용은 public 서브넷)."
  }
  precondition {
    condition     = !local.internet_facing || local.routing.has_public
    error_message = "외부용 ALB(${local.p}, alb_internal = false)는 01-network enable_public = true가 필요합니다."
  }
}

output "sg_rules" {
  description = "적용한 SG 규칙 (기본 규칙 + sg_rules.csv)"
  value = {
    ingress = module.sg_ingress.rules
    egress  = module.sg_egress.rules
  }
}

output "sg_base_rules" {
  description = "코드 기본 SG 규칙 서명 (CSV에 같은 규칙을 넣으면 plan에서 막힘)"
  value       = local.base_signatures
}

output "agent_log_groups" {
  value = { for k, m in module.agent_log : k => m.name }
}

output "cloudwatch_agent" {
  description = "CloudWatch Agent SSM 연결 (이름 → ID)"
  value       = module.cwagent.association_ids
}

output "data_volumes" {
  description = "데이터 볼륨 (\"<server_no>-<no>\" → 이름, 볼륨 ID, 서버, 마운트 경로)"
  value = {
    for k, v in local.data_volumes : k => {
      name        = "${local.np}-vol-${local.p}${v.dev}-${v.server.nn}-${v.server.az_s}"
      volume_id   = module.data_volume[k].id
      server      = v.server_no
      mount_point = v.mount_pt
    }
  }
}

output "volume_mount" {
  description = "마운트 SSM 연결 (서버마다)"
  value       = module.volume_mount.association_ids
}

output "autoscale" {
  description = "자동 확장 (없으면 null)"
  value = local.autoscale ? {
    asg_name           = module.asg[0].name
    launch_template_id = module.asg_lt[0].id
    image_id           = local.asg_ami
    initial_image      = local.make_image
    image_server       = local.image_server
  } : null
}

output "auto_grow" {
  description = "EBS 자동 증설 (알람 이름, 적용 크기)"
  value = {
    alarms           = keys(module.grow_alarm.arns)
    root_volume_size = local.root_volume_size
    data_volume_size = local.data_volume_size
    any              = local.grow_any
  }
}
