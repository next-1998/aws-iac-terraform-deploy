############################################################
# ALB (purposes.csv alb = true인 용도만)
#   internal = true (기본): 내부용. 태그 Use-alb(private) 서브넷 → 없으면 01-network edge, private 존에 레코드
#   internal = false       : 외부용. 태그 Use-alb(public) 서브넷 → 없으면 public, public 존 + private 존에 레코드 (01-network enable_public 필요)
#   인증서가 있으면 80 → 443 리다이렉트, 443 → 서버 / 없으면 80 → 서버
#   대상 그룹에 이 용도 고정 서버를 모두 붙임 (확장 서버는 ASG가 자동 등록)
############################################################
locals {
  internet_facing = local.alb_on && !try(var.alb.internal, true)
  alb_name        = "${local.np}-alb-${local.p}-01"

  use_https = var.alb_certificate_arn != null
  alb_ports = !local.alb_on ? [] : (local.use_https ? tolist([80, 443]) : tolist([80]))

  alb_subnet_ids = !local.alb_on ? [] : [
    for az in local.azs : try(module.alb_subnet_use[0].found, false) ? module.alb_subnet_use[0].subnet_ids[az] : lookup(var.alb.internal ? local.network.subnets.ids.edge : local.network.subnets.ids.public, az, null)
  ]

  tg_arn = try(module.alb_tg[0].target_group_arn["app"], null)

  listener_candidates = {
    http_redirect = { port = 80, protocol = "HTTP", redirect = { port = "443", protocol = "HTTPS", status_code = "HTTP_301" } }
    https         = { port = 443, protocol = "HTTPS", certificate_arn = var.alb_certificate_arn, forward = { arn = local.tg_arn } }
    http_forward  = { port = 80, protocol = "HTTP", forward = { arn = local.tg_arn } }
  }
  listener_keys = local.use_https ? ["http_redirect", "https"] : ["http_forward"]
  alb_listeners = { for k, v in local.listener_candidates : k => v if local.alb_on && contains(local.listener_keys, k) }

  record_name = !local.alb_on ? null : coalesce(var.alb.record_name, local.p)
  record_zones = local.alb_on && local.dns.zone_name != null ? merge(
    { private = local.dns.private_zone_id },
    local.internet_facing && local.dns.public_zone_id != null ? { public = local.dns.public_zone_id } : {}, # public 존이 없으면 output alb가 막음
  ) : {}
}

module "alb_subnet_use" {
  source = "../../../aws-iac-terraform-module/module/_subnet_use_lookup"
  count  = local.alb_on && var.subnet_lookup ? 1 : 0

  label  = "ALB 서브넷 (${local.p})"
  vpc_id = local.base.vpc_id
  azs    = local.azs
  use    = "alb"
  tier   = var.alb.internal ? "private" : "public"
}

module "alb" {
  source = "../../../aws-iac-terraform-module/module/network/aws-elb-workload/lb"
  count  = local.alb_on ? 1 : 0

  name                             = local.alb_name
  load_balancer_type               = "application"
  internal                         = var.alb.internal
  subnet_id_list                   = local.alb_subnet_ids
  lb_sg_id_list                    = [local.sg_ids.alb]
  enable_cross_zone_load_balancing = true
  enable_deletion_protection       = var.alb_deletion_protection
  drop_invalid_header_fields       = true

  # 접근·연결 로그: <버킷>/<VPC 이름>/elb/<ALB 이름>/access-logs|connection-logs/ (로그 경로 규칙)
  access_logs = var.access_log_bucket != null ? {
    bucket  = var.access_log_bucket
    prefix  = "${local.base.vpc_name}/elb/${local.alb_name}/access-logs"
    enabled = "true"
  } : {}
  connection_logs = var.access_log_bucket != null ? {
    bucket  = var.access_log_bucket
    prefix  = "${local.base.vpc_name}/elb/${local.alb_name}/connection-logs"
    enabled = "true"
  } : {}

  common_tags   = var.common_tags
  resource_tags = local.resource_tags
  site          = local.site
  stack         = local.name
  key_target    = local.key
}

# WAF (purposes.csv waf_acl_arn)
module "alb_waf" {
  source = "../../../aws-iac-terraform-module/module/network/aws-elb-workload/waf-association"
  count  = local.alb_on && try(var.alb.waf_acl_arn, null) != null ? 1 : 0

  resource_arn = module.alb[0].elb.arn
  web_acl_arn  = var.alb.waf_acl_arn
}

module "alb_tg" {
  source = "../../../aws-iac-terraform-module/module/network/aws-elb-workload/target-group"
  count  = local.alb_on ? 1 : 0

  vpc_id = local.base.vpc_id
  target_groups = {
    app = {
      name         = "${local.np}-tg-${local.p}-01"
      port         = var.alb.app_port
      protocol     = "HTTP"
      health_check = { path = var.alb.health_check_path }
    }
  }

  common_tags   = var.common_tags
  resource_tags = local.resource_tags
  site          = local.site
  stack         = local.name
  key_target    = local.key
}

module "alb_tg_attachment" {
  source = "../../../aws-iac-terraform-module/module/network/aws-elb-workload/target-attachment"
  count  = local.alb_on ? 1 : 0

  attachments = {
    for k, s in local.servers : "app-${s.nn}" => {
      target_group_arn = local.tg_arn
      target_id        = module.ec2[k].ec2_instance.id
      port             = var.alb.app_port
    }
  }
}

module "alb_listener" {
  source = "../../../aws-iac-terraform-module/module/network/aws-elb-workload/listener"
  count  = local.alb_on ? 1 : 0

  load_balancer_arn = module.alb[0].elb.arn
  listeners         = local.alb_listeners

  common_tags   = var.common_tags
  resource_tags = local.resource_tags
  site          = local.site
  stack         = local.name
  key_target    = local.key
}

module "alb_record" {
  source   = "../../../aws-iac-terraform-module/module/network/aws-route53-workload/records"
  for_each = local.record_zones

  zone_id   = each.value
  zone_name = local.dns.zone_name
  records = {
    app = {
      name = local.record_name
      type = "A"
      alias = {
        name                   = module.alb[0].elb.dns_name
        zone_id                = module.alb[0].elb.zone_id
        evaluate_target_health = true
      }
    }
  }
}
