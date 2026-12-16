############################################################
# EFS 목록 CSV (선택): src/efs.csv
#   형식: src/efs.example.csv, 열 설명은 src/README.md
#   파일 시스템마다 자주 정하는 값만 CSV로 받고, 나머지는 tfvars 항목(efs)과 같은 기본값을 씁니다.
#   한 EFS는 tfvars(efs)나 CSV 한 곳에만 적습니다 (같은 키면 plan에서 막힘)
#   추가 허용 대역이 필요하면 tfvars(allowed_cidrs) 또는 EFS별 SG CSV (deployment/efs-core/src/efs-<키>.sg_rules.csv)
############################################################
variable "efs_csv" {
  description = "EFS 목록 CSV 내용 (테스트용). null이면 src/efs.csv를 읽음 (없으면 CSV EFS 없음)"
  type        = string
  default     = null
}

locals {
  # Excel "CSV UTF-8" 저장 시 붙는 BOM과 Windows 줄바꿈 제거
  efs_csv_text = trimprefix(replace(var.efs_csv != null ? var.efs_csv : module.efs_csv_src.content, "\r\n", "\n"), "﻿")
  efs_csv_rows = trimspace(local.efs_csv_text) == "" ? [] : csvdecode(local.efs_csv_text)

  efs_csv_parsed = [
    for i, r in local.efs_csv_rows : {
      line             = i + 2 # 헤더가 1행
      no               = trimspace(try(r.no, ""))
      name             = trimspace(try(r.name, ""))
      ia_days          = trimspace(try(r.ia_days, ""))
      backup           = lower(trimspace(try(r.backup, "")))
      performance_mode = trimspace(try(r.performance_mode, ""))
      throughput_mode  = lower(trimspace(try(r.throughput_mode, "")))
      project_access   = lower(trimspace(try(r.project_access, "")))
    } if trimspace(join("", [for k, v in r : v if k != "memo"])) != "" # 빈 행은 건너뜀
  ]

  efs_csv_checks = [
    for r in local.efs_csv_parsed : {
      r = r
      ok = {
        no          = can(regex("^[1-9][0-9]*$", r.no)) && length([for x in local.efs_csv_parsed : x if x.no == r.no]) == 1
        name        = can(regex("^[a-z][a-z0-9]{0,11}$", r.name)) && length([for x in local.efs_csv_parsed : x if x.name == r.name]) == 1
        ia_days     = r.ia_days == "" || contains(["0", "1", "7", "14", "30", "60", "90", "180", "270", "365"], r.ia_days)
        backup      = contains(["", "true", "false"], r.backup)
        performance = contains(["", "generalPurpose", "maxIO"], r.performance_mode)
        throughput  = contains(["", "elastic", "bursting"], r.throughput_mode)
        project     = contains(["true", "false"], r.project_access)
        unique      = !contains(keys(var.efs), r.name)
      }
    }
  ]
  efs_csv_messages = {
    no          = "no는 1 이상 정수이고 중복되면 안 됨"
    name        = "name(EFS 키)은 소문자로 시작하는 소문자·숫자 12자 이하이고 중복되면 안 됨"
    ia_days     = "ia_days는 0(끔), 1, 7, 14, 30, 60, 90, 180, 270, 365 또는 빈칸(30)"
    backup      = "backup은 true, false 또는 빈칸(true)"
    performance = "performance_mode는 generalPurpose, maxIO 또는 빈칸(generalPurpose)"
    throughput  = "throughput_mode는 elastic, bursting 또는 빈칸(elastic). provisioned는 tfvars로"
    project     = "project_access는 true 또는 false (필수 협의값: 프로젝트 수행자가 이 EFS에 접근하는지)"
    unique      = "tfvars(efs)에 같은 키가 있음 (한 EFS는 tfvars나 CSV 한 곳에만)"
  }
  efs_csv_errors = concat(
    length(local.efs_csv_rows) > 0 && !alltrue([for c in ["no", "name", "project_access"] : contains(keys(local.efs_csv_rows[0]), c)]) ? ["필수 열 없음: no, name, project_access (헤더 예: efs.example.csv)"] : [],
    flatten([for c in local.efs_csv_checks : [for k, ok in c.ok : "${c.r.line}행(${c.r.name}): ${local.efs_csv_messages[k]}" if !ok]]),
  )

  # 기본값: variables.tf의 efs optional 기본값과 같아야 함 (tests: csv_efs_matches_tfvars_defaults)
  csv_efs = length(local.efs_csv_errors) > 0 ? {} : {
    for r in local.efs_csv_parsed : r.name => {
      ia_days          = r.ia_days == "" ? 30 : tonumber(r.ia_days)
      backup           = r.backup != "false"
      allowed_cidrs    = null
      performance_mode = r.performance_mode == "" ? "generalPurpose" : r.performance_mode
      throughput_mode  = r.throughput_mode == "" ? "elastic" : r.throughput_mode
      project_access   = r.project_access == "true"
    }
  }

  # tfvars + CSV (이 단계가 만드는 모든 EFS)
  all_efs = merge(var.efs, local.csv_efs)
}

output "efs_csv_check" {
  description = "CSV로 만든 EFS 키 (오류가 있으면 plan에서 막음)"
  value       = sort(keys(local.csv_efs))

  precondition {
    condition     = length(local.efs_csv_errors) == 0
    error_message = "02-efs/src/${coalesce(module.efs_csv_src.file, "efs.csv")} 오류: ${join(" / ", local.efs_csv_errors)}"
  }
}

# 환경별 파일: src/efs.<environment>.csv → 없으면 src/efs.csv (deployment/csv-file)
module "efs_csv_src" {
  source      = "../deployment/csv-file"
  path        = "${path.module}/src/efs.csv"
  environment = var.environment
  label       = "02-efs/src"
}
