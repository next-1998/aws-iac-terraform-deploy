############################################################
# SG 규칙 (SG는 ec2-common이 먼저 만듦: 용도끼리 sg:<용도>.<sg>로 참조해도 순환 없음)
#   app <np>-sg-<용도>-01    : 서비스 포트. 서버·확장 서버에 붙음
#   acc <np>-sg-<용도>acc-01 : 다른 시스템 연동 (sg_rules.csv에 acc 줄이 있을 때만). 서버·확장 서버에 붙음
#   alb <np>-sg-<용도>alb-01 : ALB 허용 대역 (ALB를 켠 용도만). ALB에 붙음
#   서버 관리 접근(SSH 등)은 공통 SG (ec2-common/src/sg_rules.csv, project_access)
#
#   1) 기본 규칙 (이 파일)
#      app 인바운드 : ALB SG → app_port (ALB를 켠 경우)
#      app 아웃바운드: VPC 대역 전체, S3/DynamoDB gateway endpoint(443)
#      alb 인바운드 : 80/443 ← 기본 대역 (내부용 VPC + 사내망, 외부용 0.0.0.0/0). sg_rules.csv에 alb 인바운드 줄이 있으면 그 줄만
#      alb 아웃바운드: app_port → 이 용도 app SG
#   2) 사이트 규칙 (03-compute src/sg_rules.csv의 이 용도 행)
############################################################
data "aws_region" "current" {}

# gateway endpoint(S3, DynamoDB)의 AWS 관리형 prefix list
data "aws_prefix_list" "gateway" {
  for_each = toset(keys(local.network.endpoints.gateway))
  name     = "com.amazonaws.${data.aws_region.current.region}.${each.key}"
}

locals {
  alb_on = var.alb != null

  # 이 용도 SG (CSV sg 열 이름 → ID). ec2-common이 만든 것 (<용도>.<sg>)
  sg_ids = {
    for s in ["app", "acc", "alb"] : s => var.common.purpose_sg_ids["${local.p}.${s}"]
    if contains(keys(var.common.purpose_sg_ids), "${local.p}.${s}")
  }

  # ALB 허용 대역: sg_rules.csv에 alb 인바운드 줄이 있으면 그 줄만, 없으면 기본 대역
  alb_csv_ingress   = length([for r in var.sg_rules : r if lower(trimspace(lookup(r, "sg", ""))) == "alb" && lower(trimspace(lookup(r, "direction", ""))) == "ingress"]) > 0
  alb_default_cidrs = !local.alb_on || local.alb_csv_ingress ? [] : (var.alb.internal ? distinct(concat(local.base.vpc_cidrs, local.routing.corp_cidrs)) : ["0.0.0.0/0"])

  base_ingress = merge(
    local.alb_on ? {
      "base|app|alb" = {
        security_group_id            = local.sg_ids.app
        ip_protocol                  = "tcp"
        from_port                    = var.alb.app_port
        to_port                      = var.alb.app_port
        referenced_security_group_id = local.sg_ids.alb
        description                  = "from ${local.service_group} ALB"
      }
    } : {},
    { for pair in setproduct(local.alb_ports, local.alb_default_cidrs) : "base|alb|${pair[0]}|${pair[1]}" => {
      security_group_id = local.sg_ids.alb
      ip_protocol       = "tcp"
      from_port         = pair[0]
      to_port           = pair[0]
      cidr_ipv4         = pair[1]
      description       = "HTTP(S) to ALB"
    } },
  )

  base_egress = merge(
    { for c in local.base.vpc_cidrs : "base|app|vpc|${c}" => {
      security_group_id = local.sg_ids.app
      ip_protocol       = "-1"
      cidr_ipv4         = c
      description       = "to VPC"
    } },
    { for k, pl in data.aws_prefix_list.gateway : "base|app|gateway|${k}" => {
      security_group_id = local.sg_ids.app
      ip_protocol       = "tcp"
      from_port         = 443
      to_port           = 443
      prefix_list_id    = pl.id
      description       = "to ${k} gateway endpoint"
    } },
    local.alb_on ? {
      "base|alb|app" = {
        security_group_id            = local.sg_ids.alb
        ip_protocol                  = "tcp"
        from_port                    = var.alb.app_port
        to_port                      = var.alb.app_port
        referenced_security_group_id = local.sg_ids.app
        description                  = "to ${local.service_group} servers"
      }
    } : {},
  )

  # 기본 규칙 서명·한도 가중치 (CSV에 같은 규칙이 있거나 한도를 넘으면 plan에서 막음)
  pl_weights = try(local.routing.prefix_list_max_entries, {})
  base_meta = concat(
    local.alb_on ? [{ sig = "app|ingress|tcp|${var.alb.app_port}|${var.alb.app_port}|sg:alb", w = 1 }] : [],
    [for pair in setproduct(local.alb_ports, local.alb_default_cidrs) : { sig = "alb|ingress|tcp|${pair[0]}|${pair[0]}|cidr:${lower(pair[1])}", w = 1 }],
    [for c in local.base.vpc_cidrs : { sig = "app|egress|-1|||cidr:${lower(c)}", w = 1 }],
    [for k, pl in data.aws_prefix_list.gateway : { sig = "app|egress|tcp|443|443|pl:${lower(pl.id)}", w = 1 }],
    local.alb_on ? [{ sig = "alb|egress|tcp|${var.alb.app_port}|${var.alb.app_port}|sg:app", w = 1 }] : [],
  )
  base_signatures = [for m in local.base_meta : m.sig]
  base_weights = {
    for k, ws in { for m in local.base_meta : join("|", slice(split("|", m.sig), 0, 2)) => m.w... } : k => sum(ws)
  }
}

module "sg_rules_csv" {
  source              = "../../../aws-iac-terraform-module/module/_sg_rules_csv"
  base_signatures     = local.base_signatures
  base_weights        = local.base_weights
  prefix_list_weights = local.pl_weights
  rule_limit          = var.sg_rule_limit
  source_name         = "${var.sg_rules_source} (${local.p})"

  rows   = var.sg_rules
  sg_ids = local.sg_ids
  # sg:<이름>으로 참조할 수 있는 다른 SG: 공통 SG + 모든 용도 SG (<용도>.<app|acc|alb>)
  source_sg_ids   = merge(var.common.purpose_sg_ids, { common = var.common.common_sg_id })
  prefix_list_ids = local.routing.prefix_list_ids
  port_aliases    = { ssh = try(var.common.ssh_port, 22) } # CSV 포트 칸의 ssh = 03-compute ssh_port
}

module "sg_ingress" {
  source = "../../../aws-iac-terraform-module/module/security/aws-securitygroup-workload/ingress-rule"
  rules  = merge(local.base_ingress, module.sg_rules_csv.ingress)
}

module "sg_egress" {
  source = "../../../aws-iac-terraform-module/module/security/aws-securitygroup-workload/egress-rule"
  rules  = merge(local.base_egress, module.sg_rules_csv.egress)
}
