############################################################
# 클러스터 추가 SG <np>-sg-eks<키>-01 (컨트롤 플레인 ENI에 붙음)
#   EKS가 만드는 클러스터 SG(컨트롤 플레인 ↔ 노드 전체 허용)는 따로 있고, 노드 launch template에도 붙임 (eks-nodegroup)
#   1) 기본 규칙: API 443 ← EKS 관리 서버(04-eks eksadm) SG
#   2) 사이트 규칙: src/sg_rules.csv (sg 열: cluster). 예: 사내 배포 도구 → API 443
############################################################
module "sg" {
  source = "../../../aws-iac-terraform-module/module/security/aws-securitygroup-workload/security-group"

  name        = "${local.np}-sg-eks${var.cluster_key}-01"
  description = "${local.cluster_name} API (rules from eks-common/src/sg_rules.csv)"
  vpc_id      = local.base.vpc_id

  common_tags   = var.common_tags
  resource_tags = local.resource_tags
  site          = local.site
  stack         = var.name
  key_target    = "eks${var.cluster_key}"
}

locals {
  sg_ids            = { cluster = module.sg.securitygroup_id }
  sg_rules_csv_file = "${path.module}/src/sg_rules.csv"
  sg_rules_csv      = var.sg_rules_csv != null ? var.sg_rules_csv : module.sg_rules_csv_src.content

  # 04-eks가 같은 state에서 eksadm을 만들므로 SG ID는 apply 전까지 모름 → 객체가 있는지(var.eksadm != null)로 분기
  eksadm_on    = var.eksadm != null
  eksadm_sg_id = try(var.eksadm.sg_id, null)
  base_ingress = !local.eksadm_on ? {} : {
    "base|cluster|eksadm" = {
      security_group_id            = module.sg.securitygroup_id
      ip_protocol                  = "tcp"
      from_port                    = 443
      to_port                      = 443
      referenced_security_group_id = local.eksadm_sg_id
      description                  = "Kubernetes API from EKS admin server"
    }
  }
  base_signatures = !local.eksadm_on ? [] : ["cluster|ingress|tcp|443|443|sg:eksadm"] # CSV의 sg:eksadm과 같은 서명
  base_weights    = { "cluster|ingress" = length(local.base_ingress) }
}

module "sg_rules_csv" {
  source              = "../../../aws-iac-terraform-module/module/_sg_rules_csv"
  base_signatures     = local.base_signatures
  base_weights        = local.base_weights
  prefix_list_weights = try(local.routing.prefix_list_max_entries, {})
  rule_limit          = var.sg_rule_limit
  source_name         = "eks-common/src/${basename(module.sg_rules_csv_src.path)}"

  csv             = local.sg_rules_csv
  sg_ids          = local.sg_ids
  source_sg_ids   = !local.eksadm_on ? {} : { eksadm = local.eksadm_sg_id }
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
