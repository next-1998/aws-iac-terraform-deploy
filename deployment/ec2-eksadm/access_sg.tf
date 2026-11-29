############################################################
# 접근자 SG <접두어>-sg-<용도>acc-01 (서비스 SG와 따로, 서버·자동 확장 서버에 함께 붙임)
#   01-network 접근자 목록(access_lists: admin, developer, project_adm, project_dev)을 SSH 포트(03-compute ssh_port)로 허용
#   prefix list는 IP가 0개여도 max_entries만큼 SG 한도(60)를 쓰므로, 서비스 SG(Access-* 대역·CSV 규칙)와 한도를 나눠 씀
#   IP는 01-network prefix_lists.csv에서만 고침. 운영 모드면 operation = false 목록(project_*)은 common이 빼서 규칙이 지워짐
############################################################
locals {
  # 수행자 목록(project_*)은 이 리소스의 project_access = true일 때만 (협의값)
  access_lists  = { for n, a in try(var.common.access_lists, {}) : n => a if !try(a.project, false) || var.project_access }
  access_weight = sum(concat([0], [for n, a in local.access_lists : a.max_entries]))
}

module "access_sg" {
  source = "../../../aws-iac-terraform-module/module/security/aws-securitygroup-workload/security-group"
  count  = length(local.access_lists) > 0 ? 1 : 0

  name        = "${local.np}-sg-${local.purpose}acc-01"
  description = "${var.name} access lists (prefix lists from 01-network, SSH)"
  vpc_id      = local.base.vpc_id

  common_tags   = var.common_tags
  resource_tags = local.resource_tags
  site          = local.site
  stack         = var.name
  key_target    = "${local.key}_acc"
}

module "access_ingress" {
  source = "../../../aws-iac-terraform-module/module/security/aws-securitygroup-workload/ingress-rule"
  rules = length(local.access_lists) == 0 ? {} : {
    for n, a in local.access_lists : "access|${n}" => {
      security_group_id = module.access_sg[0].securitygroup_id
      ip_protocol       = "tcp"
      from_port         = try(var.common.ssh_port, 22)
      to_port           = try(var.common.ssh_port, 22)
      prefix_list_id    = a.id
      description       = "from access list ${n}"
    }
  }
}

locals {
  # 리소스에 붙일 SG: 서비스 SG + 접근자 SG (있을 때)
  access_sg_ids = [for s in module.access_sg : s.securitygroup_id]
}

output "access_sg_check" {
  description = "접근자 SG 규칙 한도 (prefix list max_entries 합)"
  value       = local.access_weight

  precondition {
    condition     = local.access_weight <= var.sg_rule_limit
    error_message = "접근자 SG 규칙이 한도를 넘습니다: 접근자 목록 max_entries 합 ${local.access_weight} > ${var.sg_rule_limit}. 01-network access_lists의 max_entries를 줄이거나 IP를 대역으로 묶으세요."
  }
}

