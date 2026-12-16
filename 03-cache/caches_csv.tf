############################################################
# 캐시 목록 CSV (선택): src/caches.csv
#   형식: src/caches.example.csv, 열 설명은 src/README.md
#   캐시마다 자주 정하는 값만 CSV로 받고, 나머지는 tfvars 항목(cache)과 같은 기본값을 씁니다.
#   한 캐시는 tfvars(cache)나 CSV 한 곳에만 적습니다 (같은 키면 plan에서 막힘)
#   CSV에 없는 설정(파라미터, 추가 허용 대역, 스냅샷 복원 등)이 필요한 캐시는 tfvars로 적습니다. SG 규칙은 캐시별 SG CSV
############################################################
variable "caches_csv" {
  description = "캐시 목록 CSV 내용 (테스트용). null이면 src/caches.csv를 읽음 (없으면 CSV 캐시 없음)"
  type        = string
  default     = null
}

locals {
  # Excel "CSV UTF-8" 저장 시 붙는 BOM과 Windows 줄바꿈 제거
  caches_csv_text = trimprefix(replace(var.caches_csv != null ? var.caches_csv : module.caches_csv_src.content, "\r\n", "\n"), "﻿")
  caches_csv_rows = trimspace(local.caches_csv_text) == "" ? [] : csvdecode(local.caches_csv_text)

  caches_csv_parsed = [
    for i, r in local.caches_csv_rows : {
      line           = i + 2 # 헤더가 1행
      no             = trimspace(try(r.no, ""))
      name           = trimspace(try(r.name, ""))
      engine         = lower(trimspace(try(r.engine, "")))
      engine_version = trimspace(try(r.engine_version, ""))
      node_type      = trimspace(try(r.node_type, ""))
      replicas       = trimspace(try(r.replicas, ""))
      backup         = lower(trimspace(try(r.backup, "")))
      retention      = trimspace(try(r.backup_retention_days, ""))
      project_access = lower(trimspace(try(r.project_access, "")))
    } if trimspace(join("", [for k, v in r : v if k != "memo"])) != "" # 빈 행은 건너뜀
  ]

  caches_csv_checks = [
    for r in local.caches_csv_parsed : {
      r = r
      ok = {
        no        = can(regex("^[1-9][0-9]*$", r.no)) && length([for x in local.caches_csv_parsed : x if x.no == r.no]) == 1
        name      = can(regex("^[a-z][a-z0-9]{0,11}$", r.name)) && length([for x in local.caches_csv_parsed : x if x.name == r.name]) == 1
        engine    = contains(["", "valkey", "redis"], r.engine)
        version   = r.engine_version == "" || can(regex("^[0-9]+(\\.[0-9]+)?$", r.engine_version))
        node_type = r.node_type == "" || startswith(r.node_type, "cache.")
        replicas  = r.replicas == "" || contains(["0", "1", "2", "3", "4", "5"], r.replicas)
        backup    = contains(["", "true", "false"], r.backup)
        retention = r.retention == "" || try(tonumber(r.retention) >= 1 && tonumber(r.retention) <= 35 && tonumber(r.retention) == floor(tonumber(r.retention)), false)
        project   = contains(["true", "false"], r.project_access)
        unique    = !contains(keys(var.cache), r.name)
      }
    }
  ]
  caches_csv_messages = {
    no        = "no는 1 이상 정수이고 중복되면 안 됨"
    name      = "name(캐시 키)은 소문자로 시작하는 소문자·숫자 12자 이하이고 중복되면 안 됨"
    engine    = "engine은 valkey, redis 또는 빈칸(valkey)"
    version   = "engine_version은 숫자 버전 (예: 8.1, 7.1) 또는 빈칸"
    node_type = "node_type은 cache.로 시작 (예: cache.t4g.micro) 또는 빈칸"
    replicas  = "replicas는 0~5 또는 빈칸(운영 모드면 1, 아니면 0)"
    backup    = "backup은 true, false 또는 빈칸"
    retention = "backup_retention_days는 1~35 정수 또는 빈칸(7)"
    project   = "project_access는 true 또는 false (필수 협의값: 프로젝트 수행자가 이 캐시에 접근하는지)"
    unique    = "tfvars(cache)에 같은 키가 있음 (한 캐시는 tfvars나 CSV 한 곳에만)"
  }
  caches_csv_errors = concat(
    length(local.caches_csv_rows) > 0 && !alltrue([for c in ["no", "name", "project_access"] : contains(keys(local.caches_csv_rows[0]), c)]) ? ["필수 열 없음: no, name, project_access (헤더 예: caches.example.csv)"] : [],
    flatten([for c in local.caches_csv_checks : [for k, ok in c.ok : "${c.r.line}행(${c.r.name}): ${local.caches_csv_messages[k]}" if !ok]]),
  )

  # 기본값: variables.tf의 cache optional 기본값과 같아야 함 (tests: csv_cache_matches_tfvars_defaults)
  csv_cache = length(local.caches_csv_errors) > 0 ? {} : {
    for r in local.caches_csv_parsed : r.name => {
      engine                     = r.engine == "" ? "valkey" : r.engine
      engine_version             = r.engine_version == "" ? null : r.engine_version
      node_type                  = r.node_type == "" ? "cache.t4g.micro" : r.node_type
      port                       = 6379
      replicas                   = r.replicas == "" ? null : tonumber(r.replicas)
      parameters                 = []
      backup                     = r.backup == "true"
      backup_retention_days      = r.retention == "" ? 7 : tonumber(r.retention)
      snapshot_name              = null
      allowed_cidrs              = null
      auto_minor_version_upgrade = false
      apply_immediately          = false
      log_retention_days         = 14
      project_access             = r.project_access == "true"
    }
  }

  # tfvars + CSV (이 단계가 만드는 모든 캐시)
  all_cache = merge(var.cache, local.csv_cache)
}

output "caches_csv_check" {
  description = "CSV로 만든 캐시 키 (오류가 있으면 plan에서 막음)"
  value       = sort(keys(local.csv_cache))

  precondition {
    condition     = length(local.caches_csv_errors) == 0
    error_message = "03-cache/src/${coalesce(module.caches_csv_src.file, "caches.csv")} 오류: ${join(" / ", local.caches_csv_errors)}"
  }
}

# 환경별 파일: src/caches.<environment>.csv → 없으면 src/caches.csv (deployment/csv-file)
module "caches_csv_src" {
  source      = "../deployment/csv-file"
  path        = "${path.module}/src/caches.csv"
  environment = var.environment
  label       = "03-cache/src"
}
