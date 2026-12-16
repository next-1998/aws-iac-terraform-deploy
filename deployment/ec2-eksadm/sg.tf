############################################################
# 보안 그룹 (보안 기본값 → 필요한 것만 추가)
#   SG는 규칙 없이 만들고, 규칙은 두 곳에서 붙입니다.
#   1) 기본 규칙 (이 파일): 서비스 동작에 꼭 필요한 최소 규칙
#      app 아웃바운드: VPC 대역 전체 (EKS API private endpoint, VPC endpoint), S3/DynamoDB gateway endpoint(443, 도구 버킷)
#      인바운드 기본 규칙 없음 (관리 서버는 서비스 포트가 없음)
#   2) 사이트 규칙 (src/sg_rules.csv): 고객사와 협의한 추가 규칙
#      CSV의 sg 열: app (서버 SG). 대상 sg:common 은 서버 접근 SG (eksadm-common)
#   서버 접근(SSH 등)은 eksadm-common의 서버 접근 SG와 이 폴더의 접근자 SG(access_sg.tf)가 담당합니다.
#   EKS API(443) 허용은 04-eks(eks-common)가 클러스터 SG에 이 SG를 출발지로 넣습니다 (같은 state).
############################################################

data "aws_region" "current" {}

# gateway endpoint(S3, DynamoDB)의 AWS 관리형 prefix list
data "aws_prefix_list" "gateway" {
  for_each = toset(keys(var.common.network.endpoints.gateway))
  name     = "com.amazonaws.${data.aws_region.current.region}.${each.key}"
}

module "sg" {
  source = "../../../aws-iac-terraform-module/module/security/aws-securitygroup-workload/security-group"

  name        = "${local.np}-sg-${local.purpose}-01"
  description = "${local.prefix} service (rules from ${var.name}/src/sg_rules.csv)"
  vpc_id      = local.base.vpc_id

  common_tags   = var.common_tags
  resource_tags = local.resource_tags
  site          = local.site
  stack         = var.name
  key_target    = local.key
}

locals {
  # CSV의 sg 열에 쓸 수 있는 이름 (이 폴더에서 만드는 SG)
  sg_ids = { app = module.sg.securitygroup_id }

  # 테스트 등에서 내용을 직접 넘기면(var.sg_rules_csv) 그 값을, 아니면 src/sg_rules.csv를 읽음
  sg_rules_csv_file = "${path.module}/src/sg_rules.csv"
  sg_rules_csv      = var.sg_rules_csv != null ? var.sg_rules_csv : module.sg_rules_csv_src.content

  base_ingress = {}

  base_egress = merge(
    { for c in local.base.vpc_cidrs : "base|app|vpc|${c}" => {
      security_group_id = module.sg.securitygroup_id
      ip_protocol       = "-1"
      cidr_ipv4         = c
      description       = "to VPC"
    } },
    { for k, p in data.aws_prefix_list.gateway : "base|app|gateway|${k}" => {
      security_group_id = module.sg.securitygroup_id
      ip_protocol       = "tcp"
      from_port         = 443
      to_port           = 443
      prefix_list_id    = p.id
      description       = "to ${k} gateway endpoint"
    } },
  )
}

locals {
  # 기본 규칙의 서명(<sg>|<방향>|<프로토콜>|<from>|<to>|<대상>)과 한도 가중치
  #   CSV에 같은 규칙이 있거나 SG 규칙 한도를 넘으면 plan에서 막기 위해 helper에 넘김
  pl_weights = try(local.routing.prefix_list_max_entries, {})
  base_meta = concat(
    [for c in local.base.vpc_cidrs : { sig = "app|egress|-1|||cidr:${lower(c)}", w = 1 }],
    # AWS 관리형 S3/DynamoDB prefix list는 규칙 1개로 계산
    [for k, p in data.aws_prefix_list.gateway : { sig = "app|egress|tcp|443|443|pl:${lower(p.id)}", w = 1 }],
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
  source_name         = "${var.name}/src/${basename(module.sg_rules_csv_src.path)}"

  csv    = local.sg_rules_csv
  sg_ids = local.sg_ids
  # sg:<이름>으로 참조할 수 있는 다른 SG: 서버 접근 SG(common) + peer_sg_ids (04-eks는 넘기지 않음)
  source_sg_ids   = merge(var.peer_sg_ids, { common = var.common.common_sg_id })
  prefix_list_ids = local.routing.prefix_list_ids
  port_aliases    = { ssh = try(var.common.ssh_port, 22) } # CSV 포트 칸의 ssh = ssh_port
}

module "sg_ingress" {
  source = "../../../aws-iac-terraform-module/module/security/aws-securitygroup-workload/ingress-rule"
  rules  = merge(local.base_ingress, module.sg_rules_csv.ingress)
}

module "sg_egress" {
  source = "../../../aws-iac-terraform-module/module/security/aws-securitygroup-workload/egress-rule"
  rules  = merge(local.base_egress, module.sg_rules_csv.egress)
}

# 환경별 파일: <이름>.<environment>.csv → 없으면 <이름>.csv (deployment/csv-file)
module "sg_rules_csv_src" {
  source      = "../csv-file"
  path        = local.sg_rules_csv_file
  environment = var.environment
}
