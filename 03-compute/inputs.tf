############################################################
# EC2 서버 입력 (ec2_input = csv | tfvars 중 하나, 2026-12-18)
#   csv   : src/servers.csv(필수), purposes.csv, volumes.csv, sg_rules.csv, policies.csv (엑셀 시트마다 CSV)
#           환경별 파일 규칙: <이름>.<환경>.csv가 있으면 그것 (deployment/csv-file)
#   tfvars: ec2_servers(필수), ec2_purposes, ec2_volumes, ec2_sg_rules, ec2_policies (칸 이름은 CSV 열과 같음)
#   읽은 뒤 같은 모양(행 목록)으로 맞춰 module repo _ec2_app_csv가 검사·묶음 → deployment/ec2-app이 용도마다 하나
############################################################
locals {
  ec2_sheets = ["servers", "purposes", "volumes", "sg_rules", "policies"]
}

module "ec2_csv" {
  source   = "../deployment/csv-file"
  for_each = toset(local.ec2_sheets)

  path        = "${path.module}/src/${each.key}.csv"
  environment = var.environment
  label       = "03-compute/src"
}

locals {
  # CSV → 행 목록 (엑셀 "CSV UTF-8" BOM·Windows 줄바꿈 정리, 행마다 위치 _line). 마지막 "" 안에 보이지 않는 BOM 문자 U+FEFF
  csv_text = { for n in local.ec2_sheets : n => trimprefix(replace(module.ec2_csv[n].content, "\r\n", "\n"), "﻿") }
  csv_rows = {
    for n, t in local.csv_text : n => trimspace(t) == "" ? [] : [for i, r in csvdecode(t) : merge(r, { _line = "${i + 2}행" })]
  }

  # tfvars → 같은 모양 (위치 = 키)
  tf_inputs = { servers = var.ec2_servers, purposes = var.ec2_purposes, volumes = var.ec2_volumes, sg_rules = var.ec2_sg_rules, policies = var.ec2_policies }
  tf_rows   = { for n, m in local.tf_inputs : n => [for k, v in m : merge(v, { _line = "[${k}]" })] }

  use_csv  = var.ec2_input == "csv"
  ec2_rows = local.use_csv ? local.csv_rows : local.tf_rows

  # 오류 메시지에 보일 위치
  ec2_sources = {
    for n in local.ec2_sheets : n => local.use_csv ? "03-compute/src/${coalesce(module.ec2_csv[n].file, "${n}.csv")}" : "ec2_${n}"
  }

  # 고르지 않은 쪽에 값이 있는 시트 (경고)
  ec2_ignored = local.use_csv ? [for n, m in local.tf_inputs : "ec2_${n}" if length(m) > 0] : [for n in local.ec2_sheets : "src/${module.ec2_csv[n].file}" if module.ec2_csv[n].file != null && length(local.csv_rows[n]) > 0]
}

module "ec2_input" {
  source = "../../aws-iac-terraform-module/module/_ec2_app_csv"

  servers  = local.ec2_rows.servers
  purposes = local.ec2_rows.purposes
  volumes  = local.ec2_rows.volumes
  policies = local.ec2_rows.policies
  sources  = local.ec2_sources

  name_prefix = local.network.base.name_prefix
  az_letters  = values(local.network.base.az_short)
}

locals {
  apps = module.ec2_input.apps

  # SG 규칙: 용도별로 나눔 (common 규칙은 deployment/ec2-common/src/sg_rules.csv: 04-eks eksadm과 같이 씀)
  sg_rows    = [for r in local.ec2_rows.sg_rules : merge(r, { purpose = trimspace(lookup(r, "purpose", "")), sg = lower(trimspace(lookup(r, "sg", ""))) }) if trimspace(join("", [for k, v in r : v if k != "_line"])) != ""]
  sg_rows_by = { for r in local.sg_rows : r.purpose => r... }
  sg_row_errors = concat(
    [for r in local.sg_rows : "${local.ec2_sources.sg_rules} ${r._line}: common 규칙(서버 관리 접근)은 deployment/ec2-common/src/sg_rules.csv에 넣습니다 (04-eks EKS 관리 서버와 같이 씀)" if r.purpose == "common" || r.sg == "common"],
    [for r in local.sg_rows : "${local.ec2_sources.sg_rules} ${r._line}: 용도 '${r.purpose}'가 servers에 없음" if r.purpose != "common" && r.sg != "common" && !contains(keys(local.apps), r.purpose)],
    [for r in local.sg_rows : "${local.ec2_sources.sg_rules} ${r._line}: alb 규칙인데 용도 '${r.purpose}'는 ALB가 없음 (purposes alb = true)" if r.sg == "alb" && try(local.apps[r.purpose].alb == null, false)],
  )

  # 용도마다 만들 SG (app 항상, alb는 ALB를 켠 용도, acc는 acc 규칙이 있는 용도)
  purpose_sgs = {
    for p, a in local.apps : p => concat(
      ["app"],
      a.alb != null ? ["alb"] : [],
      anytrue([for r in lookup(local.sg_rows_by, p, []) : r.sg == "acc"]) ? ["acc"] : [],
    )
  }
}

output "ec2_input_check" {
  description = "EC2 입력 (어디서 읽었는지, 용도, 서버 수)"
  value = {
    input    = var.ec2_input
    sources  = local.ec2_sources
    purposes = { for p, a in local.apps : p => length(a.servers) }
  }

  precondition {
    condition     = local.use_csv ? module.ec2_csv["servers"].file != null : true
    error_message = "ec2_input = csv인데 03-compute/src/servers.csv가 없습니다. src/servers.example.csv를 복사해 servers.csv로 만들거나, tfvars로 넣으려면 ec2_input = \"tfvars\"."
  }
  precondition {
    condition     = length(module.ec2_input.errors) == 0
    error_message = "EC2 입력 오류 (${length(module.ec2_input.errors)}건): ${join(" / ", module.ec2_input.errors)}"
  }
  precondition {
    condition     = length(local.sg_row_errors) == 0
    error_message = "SG 규칙 오류: ${join(" / ", local.sg_row_errors)}"
  }
}

check "ec2_input_ignored" {
  assert {
    condition     = length(local.ec2_ignored) == 0
    error_message = "ec2_input = ${var.ec2_input}이라 다음 입력은 쓰지 않습니다: ${join(", ", local.ec2_ignored)}"
  }
}
