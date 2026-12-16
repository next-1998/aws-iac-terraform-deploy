############################################################
# EFS SG 규칙
#   1) 기본 규칙(코드): NFS 2049 ← 태그 Access-efs 서브넷 대역 + allowed_cidrs. 아웃바운드 없음
#   2) 설계 때 정한 규칙: src/<name>.sg_rules.csv (예: efs-app.sg_rules.csv, sg 열: efs). 파일이 없으면 추가 규칙 없음
#      형식은 module repo module/_sg_rules_csv/README.md (EC2·RDS·캐시 SG 규칙 CSV와 같음). 예: 관리자 PC → pl:admin
############################################################
locals {
  sg_ids            = { efs = module.sg.securitygroup_id }
  sg_rules_csv_file = "${path.module}/src/${var.name}.sg_rules.csv"
  sg_rules_csv      = var.sg_rules_csv != null ? var.sg_rules_csv : module.sg_rules_csv_src.content

  base_ingress = {
    for c in local.allowed_cidrs : "nfs|${c}" => {
      security_group_id = module.sg.securitygroup_id
      ip_protocol       = "tcp"
      from_port         = 2049
      to_port           = 2049
      cidr_ipv4         = c
      description       = "NFS from ${c}"
    }
  }
  # CSV에 같은 규칙이 있거나 한도를 넘으면 plan에서 막기 위해 서명·개수를 넘김
  base_signatures = [for c in local.allowed_cidrs : "efs|ingress|tcp|2049|2049|cidr:${lower(c)}"]
  base_weights    = { "efs|ingress" = length(local.allowed_cidrs) }
}

module "sg_rules_csv" {
  source              = "../../../aws-iac-terraform-module/module/_sg_rules_csv"
  base_signatures     = local.base_signatures
  base_weights        = local.base_weights
  prefix_list_weights = try(local.routing.prefix_list_max_entries, {})
  rule_limit          = var.sg_rule_limit
  source_name         = "efs-core/src/${basename(module.sg_rules_csv_src.path)}"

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
