############################################################
# eksadm-common (04-eks: EKS 관리 서버의 1차 조합)
#   03-compute(ec2-common) 없이 EKS만 만들 수 있게, deployment/ec2-eksadm이 받는 common 값을 04-eks에서 만듦 (2026-12-04)
#   - 서브넷: routable. 태그 Use-eksadm = true (Tier = private) 서브넷이 AZ마다 있으면 그것, 없으면 Use-ec2 서브넷
#             (둘 다 01-network purpose_subnets의 use로 붙임). 자기 서브넷은 만들지 않음 → 둘 다 없으면 plan 에러
#   - 서버 접근 SG <np>-sg-eksadmcommon-01: 규칙은 ec2-common/src/sg_rules.csv (모든 EC2와 같은 서버 접근 규칙)
#   - 접근자 목록·SSH 포트 스크립트: ec2-common과 같은 규칙
#   - EBS 자동 증설·주말 중지: 02-shared Lambda(deployment/ec2-ops)를 씀. 서버에서 auto_grow·weekend_stop_enable로 켬 (기본 꺼짐)
#   - 내부망 연결이 주 용도 → routable 서브넷만 (EKS 대역 100.64 안 씀)
############################################################
locals {
  base    = var.network.base
  routing = var.network.routing
  site    = local.base.site
  np      = local.base.name_prefix
  key     = replace(var.name, "-", "_")
  azs     = local.base.azs

  resource_tags = local.base.resource_tags
}

module "subnet_eksadm" {
  source = "../../../aws-iac-terraform-module/module/_subnet_use_lookup"

  label  = "EKS 관리 서버 서브넷"
  vpc_id = local.base.vpc_id
  azs    = local.azs
  use    = "eksadm"
  tier   = "private"
}

module "subnet_ec2" {
  source = "../../../aws-iac-terraform-module/module/_subnet_use_lookup"

  label  = "EKS 관리 서버 서브넷 (Use-eksadm이 없어 EC2 서브넷)"
  vpc_id = local.base.vpc_id
  azs    = local.azs
  use    = "ec2"
  tier   = "private"
}

locals {
  subnet_use = module.subnet_eksadm.found ? "eksadm" : (module.subnet_ec2.found ? "ec2" : null)
  subnet_ids = module.subnet_eksadm.found ? module.subnet_eksadm.subnet_ids : module.subnet_ec2.subnet_ids
}

############################################################
# 서버 접근 SG (ec2-common 공통 SG와 같은 규칙: SSH, 서버 접근제어 솔루션 등. 아웃바운드는 ec2-eksadm 개별 SG)
############################################################
module "common_sg" {
  source = "../../../aws-iac-terraform-module/module/security/aws-securitygroup-workload/security-group"

  name        = "${local.np}-sg-eksadmcommon-01"
  description = "EKS admin server access (rules from ec2-common/src/sg_rules.csv)"
  vpc_id      = local.base.vpc_id

  common_tags   = var.common_tags
  resource_tags = local.resource_tags
  site          = local.site
  stack         = var.name
  key_target    = local.key
}

locals {
  sg_rules_csv_file = "${path.module}/../ec2-common/src/sg_rules.csv"
  sg_rules_csv      = var.sg_rules_csv != null ? var.sg_rules_csv : module.sg_rules_csv_src.content
}

module "sg_rules_csv" {
  source = "../../../aws-iac-terraform-module/module/_sg_rules_csv"

  source_name     = "ec2-common/src/${basename(module.sg_rules_csv_src.path)} (EKS 관리 서버)"
  csv             = local.sg_rules_csv
  sg_ids          = { common = module.common_sg.securitygroup_id }
  prefix_list_ids = local.routing.prefix_list_ids
  port_aliases    = { ssh = var.ssh_port }

  prefix_list_weights = try(local.routing.prefix_list_max_entries, {})
  rule_limit          = var.sg_rule_limit
}

module "sg_ingress" {
  source = "../../../aws-iac-terraform-module/module/security/aws-securitygroup-workload/ingress-rule"
  rules  = module.sg_rules_csv.ingress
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
