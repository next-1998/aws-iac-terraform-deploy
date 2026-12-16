############################################################
# prefix list (종류 고정 없음, 사이트에 필요한 것만 추가)
#   SG 규칙에서 IP 대신 이름으로 참조합니다 (sg_rules.csv의 source = pl:<이름>).
#   항목을 바꾸면 prefix list만 바뀌고, 참조하는 모든 SG에 자동으로 반영됩니다.
#
#   입력은 둘 중 하나 (둘 다 넣으면 plan에서 막힘)
#     - src/prefix_lists.csv (권장, 엑셀로 관리)  형식: src/prefix_lists.example.csv, module repo module/_prefix_lists_csv
#     - 01-network tfvars의 prefix_lists
############################################################
locals {
  prefix_lists_csv_file = "${path.module}/src/prefix_lists.csv"
  prefix_lists_csv      = var.prefix_lists_csv != null ? var.prefix_lists_csv : module.prefix_lists_csv_src.content
}

module "prefix_lists_csv" {
  source = "../../../aws-iac-terraform-module/module/_prefix_lists_csv"

  csv                = local.prefix_lists_csv
  source_name        = "deployment/network-base/src/${basename(module.prefix_lists_csv_src.path)}"
  other_source_count = length(var.prefix_lists)
}

locals {
  user_prefix_lists = length(var.prefix_lists) > 0 ? var.prefix_lists : module.prefix_lists_csv.prefix_lists
  # 접근자 목록(access_lists)은 항상 만듦: CSV·tfvars에 같은 이름이 있으면 그 항목, 없으면 항목 0개
  prefix_lists = merge(
    { for n, a in var.access_lists : n => { max_entries = a.max_entries, entries = {} } },
    { for n, p in local.user_prefix_lists : n => contains(keys(var.access_lists), n) ? { max_entries = var.access_lists[n].max_entries, entries = p.entries } : p },
  )
}

module "prefix_list" {
  source = "../../../aws-iac-terraform-module/module/network/aws-prefixlist-workload"

  name_prefix  = "${var.name_prefix}-pl"
  name_suffix  = "-01"
  prefix_lists = local.prefix_lists

  common_tags   = var.common_tags
  resource_tags = local.resource_tags
  site          = var.site
  stack         = local.stack
  key_target    = null
}

# 환경별 파일: <이름>.<environment>.csv → 없으면 <이름>.csv (deployment/csv-file)
module "prefix_lists_csv_src" {
  source      = "../csv-file"
  path        = local.prefix_lists_csv_file
  environment = var.environment
}
