############################################################
# ec2-ops (02-shared: EC2 운영 Lambda, 사이트에 하나씩)
#   2026-12-04 ec2-common(03-compute)에서 이동: 서비스용 EC2(03-compute)와 EKS 관리 서버(04-eks)가 같이 씀
#   - ebs_grow.tf     : EBS 자동 증설 (디스크 사용률 알람 → Lambda). ebs_auto_grow.enabled
#   - weekend_stop.tf : EC2 주말 중지 (태그 WEEKEND_STOP_ENABLE = true). weekend_stop.enabled
#   실행 위치: 01-network VPC endpoint 서브넷 (Lambda는 VPC endpoint로만 AWS API 호출. 02 단계에는 EC2 서브넷이 없음)
#     두 Lambda가 SG 하나를 같이 써서 AZ마다 IP 1개 (Lambda VPC ENI는 서브넷·SG 조합마다 하나)
#   대상 리소스는 이름·태그로 찾음 (알람 <np>-alm-*-ebsgrow-*, 태그 EBS_AUTO_GROW·WEEKEND_STOP_ENABLE) → 서버 단계가 어디든 동작
############################################################
locals {
  base          = var.network.base
  site          = local.base.site
  np            = local.base.name_prefix
  key           = replace(var.name, "-", "_")
  resource_tags = local.base.resource_tags

  any_enabled = var.ebs_auto_grow.enabled || var.weekend_stop.enabled
}

# 두 Lambda 공용 SG: 아웃바운드는 VPC endpoint(443)로만
module "ops_sg" {
  source = "../../../aws-iac-terraform-module/module/security/aws-securitygroup-workload/security-group"
  count  = local.any_enabled ? 1 : 0

  name        = "${local.np}-sg-ec2ops-01"
  description = "EC2 ops lambda: EBS auto grow, weekend stop (egress 443 to VPC endpoints only)"
  vpc_id      = local.base.vpc_id

  common_tags   = var.common_tags
  resource_tags = local.resource_tags
  site          = local.site
  stack         = var.name
  key_target    = local.key
}

module "ops_sg_egress" {
  source = "../../../aws-iac-terraform-module/module/security/aws-securitygroup-workload/egress-rule"
  rules = {
    for cidr in(local.any_enabled ? local.base.vpc_cidrs : []) : "ops|vpce|${cidr}" => {
      security_group_id = module.ops_sg[0].securitygroup_id
      ip_protocol       = "tcp"
      from_port         = 443
      to_port           = 443
      cidr_ipv4         = cidr
      description       = "to VPC endpoints"
    }
  }
}
