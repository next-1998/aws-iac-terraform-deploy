############################################################
# 공통 보안 그룹 (서버 접근 전용: SSH, 서버 접근제어 솔루션 등)
#   SG는 규칙 없이 만들고, 규칙은 src/sg_rules.csv에서 읽어 추가합니다 (보안 기본값 → 필요한 것만 추가).
#   CSV의 sg 열: common
#   아웃바운드는 두지 않습니다. 인스턴스에 같이 붙는 용도 SG(ec2-app)의 아웃바운드가 적용됩니다.
#   서비스 포트는 각 용도(ec2-app)의 용도 SG에 둡니다. 용도 SG는 아래 purpose_sg가 만들고 규칙은 ec2-app이 붙임
#   공통 SG 규칙: 이 CSV + project_access(사이트 스위치)면 수행사 SSH. 04-eks eksadm도 이 CSV를 같이 씀
############################################################

module "common_sg" {
  source = "../../../aws-iac-terraform-module/module/security/aws-securitygroup-workload/security-group"

  name        = "${local.np}-sg-ec2common-01"
  description = "server access (rules from ec2-common/src/sg_rules.csv)"
  vpc_id      = local.base.vpc_id

  common_tags   = var.common_tags
  resource_tags = local.resource_tags
  site          = local.site
  stack         = var.name
  key_target    = local.key
}

locals {
  # 테스트 등에서 내용을 직접 넘기면(var.sg_rules_csv) 그 값을, 아니면 src/sg_rules.csv를 읽음
  sg_rules_csv_file = "${path.module}/src/sg_rules.csv"
  sg_rules_csv      = var.sg_rules_csv != null ? var.sg_rules_csv : module.sg_rules_csv_src.content

  # CSV의 sg 열에 쓸 수 있는 이름 (이 폴더에서 만드는 SG)
  sg_ids = { common = module.common_sg.securitygroup_id }
}

############################################################
# 수행사 SSH (사이트 전체 스위치 project_access, 기본 false, 2026-12-18)
#   01-network 접근자 목록 중 수행사 목록(operation = false: project_adm, project_dev) → ssh_port
#   운영 모드면 목록이 빠져(locals.access_lists) 규칙도 지워짐. 관리자·개발자 접근은 CSV common 줄로 사이트가 정함
############################################################
locals {
  access_lists  = { for n, a in try(var.network.routing.access_lists, {}) : n => { id = a.id, max_entries = a.max_entries, project = !a.operation } if a.operation || !var.operation }
  project_lists = var.project_access ? { for n, a in local.access_lists : n => a if a.project } : {}

  base_ingress = {
    for n, a in local.project_lists : "base|common|project|${n}" => {
      security_group_id = module.common_sg.securitygroup_id
      ip_protocol       = "tcp"
      from_port         = var.ssh_port
      to_port           = var.ssh_port
      prefix_list_id    = a.id
      description       = "ssh from project access list ${n}"
    }
  }
  # CSV에 같은 규칙이 있거나 한도를 넘으면 plan에서 막도록 helper에 넘김
  base_signatures = [for n, a in local.project_lists : "common|ingress|tcp|${var.ssh_port}|${var.ssh_port}|pl:${lower(n)}"]
  base_weights    = length(local.project_lists) == 0 ? {} : { "common|ingress" = sum([for n, a in local.project_lists : a.max_entries]) }
}

module "sg_rules_csv" {
  source = "../../../aws-iac-terraform-module/module/_sg_rules_csv"

  source_name     = "ec2-common/src/${basename(module.sg_rules_csv_src.path)}"
  csv             = local.sg_rules_csv
  sg_ids          = local.sg_ids
  prefix_list_ids = local.routing.prefix_list_ids
  port_aliases    = { ssh = var.ssh_port }

  # 기본 규칙은 project_access 수행사 SSH뿐
  base_signatures     = local.base_signatures
  base_weights        = local.base_weights
  prefix_list_weights = try(local.routing.prefix_list_max_entries, {})
  rule_limit          = var.sg_rule_limit
}

module "sg_ingress" {
  source = "../../../aws-iac-terraform-module/module/security/aws-securitygroup-workload/ingress-rule"
  rules  = merge(local.base_ingress, module.sg_rules_csv.ingress)
}

############################################################
# 용도별 SG (규칙 없이 만들고 규칙은 deployment/ec2-app이 붙임)
#   이름: app <np>-sg-<용도>-01 / acc <np>-sg-<용도>acc-01 / alb <np>-sg-<용도>alb-01
#   Stack·ResourceKey는 용도 기준 (ec2-<용도>, ec2_<용도>[_acc|_alb]) → 옛 ec2-was·ec2-webide와 같은 모양
############################################################
locals {
  purpose_sg_list = merge([
    for p, sgs in var.purpose_sgs : {
      for s in distinct(sgs) : "${p}.${s}" => { purpose = p, sg = s }
    }
  ]...)
}

module "purpose_sg" {
  source   = "../../../aws-iac-terraform-module/module/security/aws-securitygroup-workload/security-group"
  for_each = local.purpose_sg_list

  name = "${local.np}-sg-${each.value.purpose}${each.value.sg == "app" ? "" : each.value.sg}-01"
  description = lookup({
    app = "ec2-${each.value.purpose} service (rules from 03-compute src/sg_rules.csv)"
    acc = "ec2-${each.value.purpose} integration (rules from 03-compute src/sg_rules.csv)"
    alb = "ALB for ec2-${each.value.purpose}"
  }, each.value.sg)
  vpc_id = local.base.vpc_id

  common_tags   = var.common_tags
  resource_tags = local.resource_tags
  site          = local.site
  stack         = "ec2-${each.value.purpose}"
  key_target    = each.value.sg == "app" ? "ec2_${each.value.purpose}" : "ec2_${each.value.purpose}_${each.value.sg}"
}

module "sg_egress" {
  source = "../../../aws-iac-terraform-module/module/security/aws-securitygroup-workload/egress-rule"
  rules  = module.sg_rules_csv.egress
}

# 환경별 파일: <이름>.<environment>.csv → 없으면 <이름>.csv (deployment/csv-file)
module "sg_rules_csv_src" {
  source      = "../csv-file"
  path        = local.sg_rules_csv_file
  environment = var.environment
}
