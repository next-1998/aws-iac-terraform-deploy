############################################################
# 캐시 SG 규칙
#   1) 기본 규칙(코드): 캐시 포트 ← 태그 Access-cache 서브넷 대역 + allowed_cidrs. 아웃바운드 없음
#   2) 설계 때 정한 규칙: src/<name>.sg_rules.csv (예: cache-session.sg_rules.csv, sg 열: cache). 파일이 없으면 추가 규칙 없음
#      형식은 module repo module/_sg_rules_csv/README.md (EC2·RDS SG 규칙 CSV와 같음). 예: 사내망 관리 도구 → pl:<이름>
############################################################
locals {
  sg_ids            = { cache = module.sg.securitygroup_id }
  sg_rules_csv_file = "${path.module}/src/${var.name}.sg_rules.csv"
  sg_rules_csv      = var.sg_rules_csv != null ? var.sg_rules_csv : module.sg_rules_csv_src.content

  base_ingress = {
    for c in local.allowed_cidrs : "base|cache|${c}" => {
      security_group_id = module.sg.securitygroup_id
      ip_protocol       = "tcp"
      from_port         = var.port
      to_port           = var.port
      cidr_ipv4         = c
      description       = "${var.engine} from ${c}"
    }
  }
  # CSV에 같은 규칙이 있거나 한도를 넘으면 plan에서 막기 위해 서명·개수를 넘김
  base_signatures = [for c in local.allowed_cidrs : "cache|ingress|tcp|${var.port}|${var.port}|cidr:${lower(c)}"]
  base_weights    = { "cache|ingress" = length(local.allowed_cidrs) }
}

module "sg_rules_csv" {
  source              = "../../../aws-iac-terraform-module/module/_sg_rules_csv"
  base_signatures     = local.base_signatures
  base_weights        = local.base_weights
  prefix_list_weights = try(local.routing.prefix_list_max_entries, {})
  rule_limit          = var.sg_rule_limit
  source_name         = "cache-core/src/${basename(module.sg_rules_csv_src.path)}"

  csv             = local.sg_rules_csv
  sg_ids          = local.sg_ids
  prefix_list_ids = local.routing.prefix_list_ids
}

module "sg_ingress" {
  source = "../../../aws-iac-terraform-module/module/security/aws-securitygroup-workload/ingress-rule"
  rules  = merge(local.base_ingress, module.sg_rules_csv.ingress)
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
