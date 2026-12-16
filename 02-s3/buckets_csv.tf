############################################################
# 버킷 목록 CSV (선택): src/buckets.csv
#   형식: src/buckets.example.csv, 열 설명은 src/README.md
#   버킷마다 자주 정하는 값만 CSV로 받고, 나머지는 tfvars 항목(buckets)과 같은 기본값을 씁니다.
#   한 버킷은 tfvars(buckets)나 CSV 한 곳에만 적습니다 (같은 키면 plan에서 막힘)
#   접근 정책은 버킷별 JSON (deployment/s3-core/src/s3-<키>.policy.json)
############################################################
variable "buckets_csv" {
  description = "버킷 목록 CSV 내용 (테스트용). null이면 src/buckets.csv를 읽음 (없으면 CSV 버킷 없음)"
  type        = string
  default     = null
}

locals {
  # Excel "CSV UTF-8" 저장 시 붙는 BOM과 Windows 줄바꿈 제거
  buckets_csv_text = trimprefix(replace(var.buckets_csv != null ? var.buckets_csv : module.buckets_csv_src.content, "\r\n", "\n"), "﻿")
  buckets_csv_rows = trimspace(local.buckets_csv_text) == "" ? [] : csvdecode(local.buckets_csv_text)

  buckets_csv_parsed = [
    for i, r in local.buckets_csv_rows : {
      line       = i + 2 # 헤더가 1행
      no         = trimspace(try(r.no, ""))
      name       = trimspace(try(r.name, ""))
      backup     = lower(trimspace(try(r.backup, "")))
      noncurrent = trimspace(try(r.noncurrent_days, ""))
      transition = trimspace(try(r.transition_days, ""))
      class      = upper(trimspace(try(r.storage_class, "")))
      expiration = trimspace(try(r.expiration_days, ""))
      lock_mode  = upper(trimspace(try(r.object_lock_mode, "")))
      lock_days  = trimspace(try(r.object_lock_days, ""))
      cloudfront = lower(trimspace(try(r.cloudfront, "")))
      access_log = lower(trimspace(try(r.access_log, "")))
      vpce_only  = lower(trimspace(try(r.vpce_only, "")))
    } if trimspace(join("", [for k, v in r : v if k != "memo"])) != "" # 빈 행은 건너뜀
  ]

  buckets_csv_days = "^[1-9][0-9]*$"
  buckets_csv_checks = [
    for r in local.buckets_csv_parsed : {
      r = r
      ok = {
        no         = can(regex("^[1-9][0-9]*$", r.no)) && length([for x in local.buckets_csv_parsed : x if x.no == r.no]) == 1
        name       = can(regex("^[a-z][a-z0-9]{0,11}$", r.name)) && length([for x in local.buckets_csv_parsed : x if x.name == r.name]) == 1
        backup     = contains(["", "true", "false"], r.backup)
        noncurrent = r.noncurrent == "" || can(regex(local.buckets_csv_days, r.noncurrent))
        transition = r.transition == "" || can(regex(local.buckets_csv_days, r.transition))
        class      = contains(["", "STANDARD_IA", "INTELLIGENT_TIERING", "GLACIER_IR", "GLACIER", "DEEP_ARCHIVE"], r.class)
        expiration = r.expiration == "" || can(regex(local.buckets_csv_days, r.expiration))
        lock       = (r.lock_mode == "" && r.lock_days == "") || (contains(["GOVERNANCE", "COMPLIANCE"], r.lock_mode) && can(regex(local.buckets_csv_days, r.lock_days)))
        cloudfront = contains(["", "true", "false"], r.cloudfront)
        access_log = contains(["", "true", "false"], r.access_log)
        vpce_only  = contains(["", "true", "false"], r.vpce_only)
        unique     = !contains(keys(var.buckets), r.name)
      }
    }
  ]
  buckets_csv_messages = {
    no         = "no는 1 이상 정수이고 중복되면 안 됨"
    name       = "name(버킷 키)은 소문자로 시작하는 소문자·숫자 12자 이하이고 중복되면 안 됨"
    backup     = "backup은 true, false 또는 빈칸(false)"
    noncurrent = "noncurrent_days는 1 이상 정수 또는 빈칸(30)"
    transition = "transition_days는 1 이상 정수 또는 빈칸(이동 안 함)"
    class      = "storage_class는 STANDARD_IA, INTELLIGENT_TIERING, GLACIER_IR, GLACIER, DEEP_ARCHIVE 또는 빈칸"
    expiration = "expiration_days는 1 이상 정수 또는 빈칸(삭제 안 함)"
    lock       = "object_lock_mode(GOVERNANCE | COMPLIANCE)와 object_lock_days(1 이상)는 함께 넣거나 둘 다 비움"
    cloudfront = "cloudfront는 true, false 또는 빈칸(false)"
    access_log = "access_log는 true, false 또는 빈칸(true)"
    vpce_only  = "vpce_only는 true, false 또는 빈칸(false)"
    unique     = "tfvars(buckets)에 같은 키가 있음 (한 버킷은 tfvars나 CSV 한 곳에만)"
  }
  buckets_csv_errors = concat(
    length(local.buckets_csv_rows) > 0 && !alltrue([for c in ["no", "name"] : contains(keys(local.buckets_csv_rows[0]), c)]) ? ["필수 열 없음: no, name (헤더 예: buckets.example.csv)"] : [],
    flatten([for c in local.buckets_csv_checks : [for k, ok in c.ok : "${c.r.line}행(${c.r.name}): ${local.buckets_csv_messages[k]}" if !ok]]),
  )

  # 기본값: variables.tf의 buckets optional 기본값과 같아야 함 (tests: csv_bucket_matches_tfvars_defaults)
  csv_buckets = length(local.buckets_csv_errors) > 0 ? {} : {
    for r in local.buckets_csv_parsed : r.name => {
      backup          = r.backup == "true"
      noncurrent_days = r.noncurrent == "" ? 30 : tonumber(r.noncurrent)
      transition_days = r.transition == "" ? null : tonumber(r.transition)
      storage_class   = r.class == "" ? "STANDARD_IA" : r.class
      expiration_days = r.expiration == "" ? null : tonumber(r.expiration)
      object_lock     = r.lock_mode == "" ? null : { mode = r.lock_mode, days = tonumber(r.lock_days) }
      cloudfront      = r.cloudfront == "true"
      access_log      = r.access_log != "false"
      vpce_only       = r.vpce_only == "true"
    }
  }

  # tfvars + CSV (이 단계가 만드는 모든 버킷)
  all_buckets = merge(var.buckets, local.csv_buckets)
}

output "buckets_csv_check" {
  description = "CSV로 만든 버킷 키 (오류가 있으면 plan에서 막음)"
  value       = sort(keys(local.csv_buckets))

  precondition {
    condition     = length(local.buckets_csv_errors) == 0
    error_message = "02-s3/src/${coalesce(module.buckets_csv_src.file, "buckets.csv")} 오류: ${join(" / ", local.buckets_csv_errors)}"
  }
}

# 환경별 파일: src/buckets.<environment>.csv → 없으면 src/buckets.csv (deployment/csv-file)
module "buckets_csv_src" {
  source      = "../deployment/csv-file"
  path        = "${path.module}/src/buckets.csv"
  environment = var.environment
  label       = "02-s3/src"
}
