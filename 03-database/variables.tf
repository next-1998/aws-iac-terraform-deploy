############################################################
# 03-database 입력
############################################################

variable "kms_key_administrators" {
  description = "RDS 키 관리자 (IAM role/user ARN). 비우면 계정 root 정책으로만 관리"
  type        = list(string)
  default     = []
}

# ── RDS (엔진별 DB 목록). 키 = DB 키 (이름 <접두어>-rds-<엔진 코드>-<DB 키>-01) ─────────────
variable "rds_postgres" {
  description = "PostgreSQL DB 목록 (DB 키 → 설정, deployment/rds-postgres). 비우면 만들지 않음. DB 이름 <접두어>-rds-<엔진 코드>-<DB 키>-01"
  type = map(object({
    engine_version        = optional(string, "16")
    instance_class        = optional(string, "db.t4g.micro")
    allocated_storage     = optional(number, 20)
    max_allocated_storage = optional(number, 100)
    db_name               = optional(string)
    username              = optional(string, "dbadmin")
    port                  = optional(number)
    parameters = optional(list(object({
      name         = string
      value        = string
      apply_method = optional(string, "pending-reboot")
    })), [])
    multi_az                   = optional(bool) # null이면 operation_mode = "enable"일 때만 켬
    backup_retention_days      = optional(number, 7)
    performance_insights       = optional(bool, false)
    monitoring_interval        = optional(number, 60)
    auto_minor_version_upgrade = optional(bool, false)
    apply_immediately          = optional(bool, false) # 변경을 바로 적용 (기본: 다음 유지 관리 시간)
    backup_plans               = optional(list(string), [])
    log_exports                = optional(list(string))
    log_retention_days         = optional(number, 14)
    allowed_cidrs              = optional(list(string))
    snapshot_identifier        = optional(string)
    project_access             = optional(bool) # 필수 협의값: 프로젝트 수행자(project_adm, project_dev)가 이 DB에 접근하는지. 비우면 plan에서 막힘
    nlb = optional(object({                     # 이 DB를 NLB에 연결 (기본 없음). 개별/통합은 사이트의 rds_nlb.mode. 쓰기 리스너 = DB port
      allowed_cidrs = list(string)              # NLB로 접속할 고객 접근제어 대역 (필수)
      private_ips   = optional(map(string), {}) # AZ → 고정 IP (개별 NLB일 때만, 비우면 자동)
    }))
    replicas = optional(map(object({
      instance_class       = optional(string)
      multi_az             = optional(bool, false)
      performance_insights = optional(bool)
    })), {})
  }))
  default = {}

  validation {
    condition     = alltrue([for k, v in var.rds_postgres : can(regex("^[a-z][a-z0-9]{0,11}$", k))])
    error_message = "rds_postgres의 키(DB 키)는 소문자로 시작하는 소문자·숫자 12자 이하여야 합니다 (하이픈 불가: 이름을 하이픈으로 나누기 때문)."
  }
  validation {
    # 읽기 복제본은 원본 자동 백업이 켜져 있어야 만들 수 있음
    condition     = alltrue([for k, v in var.rds_postgres : length(v.replicas) == 0 || v.backup_retention_days >= 1])
    error_message = "읽기 복제본(replicas)을 쓰는 DB는 backup_retention_days가 1 이상이어야 합니다 (원본 자동 백업 필요)."
  }
}

variable "rds_mysql" {
  description = "MySQL DB 목록 (DB 키 → 설정, deployment/rds-mysql). 비우면 만들지 않음. DB 이름 <접두어>-rds-<엔진 코드>-<DB 키>-01"
  type = map(object({
    engine_version        = optional(string, "8.0")
    instance_class        = optional(string, "db.t4g.micro")
    allocated_storage     = optional(number, 20)
    max_allocated_storage = optional(number, 100)
    db_name               = optional(string)
    username              = optional(string, "dbadmin")
    port                  = optional(number)
    parameters = optional(list(object({
      name         = string
      value        = string
      apply_method = optional(string, "pending-reboot")
    })), [])
    multi_az                   = optional(bool) # null이면 operation_mode = "enable"일 때만 켬
    backup_retention_days      = optional(number, 7)
    performance_insights       = optional(bool, false)
    monitoring_interval        = optional(number, 60)
    auto_minor_version_upgrade = optional(bool, false)
    apply_immediately          = optional(bool, false) # 변경을 바로 적용 (기본: 다음 유지 관리 시간)
    backup_plans               = optional(list(string), [])
    log_exports                = optional(list(string))
    log_retention_days         = optional(number, 14)
    allowed_cidrs              = optional(list(string))
    snapshot_identifier        = optional(string)
    project_access             = optional(bool) # 필수 협의값: 프로젝트 수행자(project_adm, project_dev)가 이 DB에 접근하는지. 비우면 plan에서 막힘
    nlb = optional(object({                     # 이 DB를 NLB에 연결 (기본 없음). 개별/통합은 사이트의 rds_nlb.mode. 쓰기 리스너 = DB port
      allowed_cidrs = list(string)              # NLB로 접속할 고객 접근제어 대역 (필수)
      private_ips   = optional(map(string), {}) # AZ → 고정 IP (개별 NLB일 때만, 비우면 자동)
    }))
    replicas = optional(map(object({
      instance_class       = optional(string)
      multi_az             = optional(bool, false)
      performance_insights = optional(bool)
    })), {})
  }))
  default = {}

  validation {
    condition     = alltrue([for k, v in var.rds_mysql : can(regex("^[a-z][a-z0-9]{0,11}$", k))])
    error_message = "rds_mysql의 키(DB 키)는 소문자로 시작하는 소문자·숫자 12자 이하여야 합니다 (하이픈 불가: 이름을 하이픈으로 나누기 때문)."
  }
  validation {
    # 읽기 복제본은 원본 자동 백업이 켜져 있어야 만들 수 있음
    condition     = alltrue([for k, v in var.rds_mysql : length(v.replicas) == 0 || v.backup_retention_days >= 1])
    error_message = "읽기 복제본(replicas)을 쓰는 DB는 backup_retention_days가 1 이상이어야 합니다 (원본 자동 백업 필요)."
  }
}

variable "rds_mariadb" {
  description = "MariaDB DB 목록 (DB 키 → 설정, deployment/rds-mariadb). 비우면 만들지 않음. DB 이름 <접두어>-rds-<엔진 코드>-<DB 키>-01"
  type = map(object({
    engine_version        = optional(string, "10.11")
    instance_class        = optional(string, "db.t4g.micro")
    allocated_storage     = optional(number, 20)
    max_allocated_storage = optional(number, 100)
    db_name               = optional(string)
    username              = optional(string, "dbadmin")
    port                  = optional(number)
    parameters = optional(list(object({
      name         = string
      value        = string
      apply_method = optional(string, "pending-reboot")
    })), [])
    multi_az                   = optional(bool) # null이면 operation_mode = "enable"일 때만 켬
    backup_retention_days      = optional(number, 7)
    performance_insights       = optional(bool, false)
    monitoring_interval        = optional(number, 60)
    auto_minor_version_upgrade = optional(bool, false)
    apply_immediately          = optional(bool, false) # 변경을 바로 적용 (기본: 다음 유지 관리 시간)
    backup_plans               = optional(list(string), [])
    log_exports                = optional(list(string))
    log_retention_days         = optional(number, 14)
    allowed_cidrs              = optional(list(string))
    snapshot_identifier        = optional(string)
    project_access             = optional(bool) # 필수 협의값: 프로젝트 수행자(project_adm, project_dev)가 이 DB에 접근하는지. 비우면 plan에서 막힘
    nlb = optional(object({                     # 이 DB를 NLB에 연결 (기본 없음). 개별/통합은 사이트의 rds_nlb.mode. 쓰기 리스너 = DB port
      allowed_cidrs = list(string)              # NLB로 접속할 고객 접근제어 대역 (필수)
      private_ips   = optional(map(string), {}) # AZ → 고정 IP (개별 NLB일 때만, 비우면 자동)
    }))
    replicas = optional(map(object({
      instance_class       = optional(string)
      multi_az             = optional(bool, false)
      performance_insights = optional(bool)
    })), {})
  }))
  default = {}

  validation {
    # 엔진이 달라도 DB 키는 겹치면 안 됨 (다음 단계로 넘기는 값이 DB 키 하나로 묶임)
    condition     = length(setintersection(keys(var.rds_mariadb), concat(keys(var.rds_postgres), keys(var.rds_mysql)))) == 0 && length(setintersection(keys(var.rds_postgres), keys(var.rds_mysql))) == 0
    error_message = "rds_postgres, rds_mysql, rds_mariadb 사이에 같은 DB 키가 있습니다. DB 키는 엔진이 달라도 겹치면 안 됩니다."
  }

  validation {
    condition     = alltrue([for k, v in var.rds_mariadb : can(regex("^[a-z][a-z0-9]{0,11}$", k))])
    error_message = "rds_mariadb의 키(DB 키)는 소문자로 시작하는 소문자·숫자 12자 이하여야 합니다 (하이픈 불가: 이름을 하이픈으로 나누기 때문)."
  }
  validation {
    # 읽기 복제본은 원본 자동 백업이 켜져 있어야 만들 수 있음
    condition     = alltrue([for k, v in var.rds_mariadb : length(v.replicas) == 0 || v.backup_retention_days >= 1])
    error_message = "읽기 복제본(replicas)을 쓰는 DB는 backup_retention_days가 1 이상이어야 합니다 (원본 자동 백업 필요)."
  }
}

variable "rds_master_passwords" {
  description = <<-EOT
    마스터 비밀번호 평문 (DB 키 → 비밀번호). 넣은 DB는 RDS 비밀번호 관리(Secrets Manager)를 끄고 이 값을 씀
      읽기 복제본은 RDS 비밀번호 관리와 같이 쓸 수 없어서 복제본이 있는 DB는 필수 (엔진 무관)
      비밀번호가 tfvars·state에 평문으로 남습니다. test.tfvars(커밋 안 함)에만 넣고, 커밋하는 terraform.tfvars에는 넣지 않습니다
  EOT
  type        = map(string)
  default     = {}
  sensitive   = true

  validation {
    condition     = alltrue([for k in keys(var.rds_master_passwords) : contains(local.rds_keys, k)]) # tfvars + databases.csv
    error_message = "rds_master_passwords의 키는 RDS DB 키(rds_postgres, rds_mysql, rds_mariadb 또는 databases.csv의 RDS 엔진)여야 합니다."
  }
  validation {
    # RDS 규칙: 8~128자, / " @ 공백 불가
    condition     = alltrue([for k, p in var.rds_master_passwords : length(p) >= 8 && length(p) <= 128 && !can(regex("[/\"@ ]", p))])
    error_message = "마스터 비밀번호는 8~128자이고 / \" @ 공백을 쓸 수 없습니다."
  }
  validation {
    condition     = alltrue([for k, v in merge(var.rds_postgres, var.rds_mysql, var.rds_mariadb) : length(v.replicas) == 0 || contains(keys(var.rds_master_passwords), k)])
    error_message = "RDS 읽기 복제본은 RDS 비밀번호 관리(Secrets Manager)와 같이 쓸 수 없습니다 (PostgreSQL·MariaDB 실계정 확인). 복제본이 있는 DB는 rds_master_passwords에 비밀번호를 넣으세요."
  }
}

variable "rds_nlb" {
  description = <<-EOT
    RDS 앞 NLB (고정 IP 용도, 특수 상황에만). null(기본)이면 NLB를 만들지 않음
      mode        : dedicated (nlb를 적은 DB마다 개별 NLB) | shared (사이트 통합 NLB 하나에 DB마다 리스너). 한 사이트에서 섞지 않음
      private_ips : 통합 NLB의 AZ → 고정 IP (shared만. 비우면 AWS가 정하고 NLB를 지울 때까지 유지)
      target_sync : NLB 대상(DB IP)을 맞추는 방법
                    apply (기본) : 배포(apply) 때 Terraform이 조회해 등록. IP가 바뀌면 이 단계를 다시 apply
                                   RDS = DB SG의 ENI IP(원본 + 대기, 장애 조치는 상태 확인이 처리)
                                   Aurora = 지금 쓰기 인스턴스 IP 하나 (장애 조치 뒤에는 다시 apply 필요)
                    lambda       : 동기화 Lambda가 1분마다 + DB 클러스터 장애 조치 때 바로 맞춤 (운영 관리 대상이 늘어 필요할 때만)
    연결할 DB는 DB 설정에 nlb = { allowed_cidrs } 를 적음 (원본·대기만 연결, 읽기 복제본은 연결하지 않음)
  EOT
  type = object({
    mode        = string
    private_ips = optional(map(string), {})
    target_sync = optional(string, "apply")
  })
  default = null

  validation {
    condition     = var.rds_nlb == null || contains(["dedicated", "shared"], try(var.rds_nlb.mode, ""))
    error_message = "rds_nlb.mode는 dedicated(개별 NLB) 또는 shared(통합 NLB)여야 합니다."
  }
  validation {
    condition     = var.rds_nlb == null || contains(["apply", "lambda"], try(var.rds_nlb.target_sync, ""))
    error_message = "rds_nlb.target_sync는 apply(배포 때 등록, 기본) 또는 lambda(동기화 Lambda)여야 합니다."
  }
  validation {
    # DB에 nlb를 적었으면 사이트 방식이 있어야 함
    condition     = var.rds_nlb != null || !anytrue([for k, v in merge(var.rds_postgres, var.rds_mysql, var.rds_mariadb, var.aurora_postgres, var.aurora_mysql) : v.nlb != null])
    error_message = "DB 설정에 nlb가 있는데 rds_nlb(개별/통합 방식)가 없습니다. rds_nlb = { mode = \"dedicated\" } 또는 { mode = \"shared\" }를 넣으세요."
  }
  validation {
    # 개별 고정 IP는 개별 NLB에만
    condition     = try(var.rds_nlb.mode, "") != "shared" || !anytrue([for k, v in merge(var.rds_postgres, var.rds_mysql, var.rds_mariadb) : length(try(v.nlb.private_ips, {})) > 0])
    error_message = "통합 NLB(shared)는 DB별 nlb.private_ips를 쓸 수 없습니다. 고정 IP는 rds_nlb.private_ips에 넣으세요."
  }
  validation {
    # 통합 NLB 리스너 포트 = 각 DB의 port(없으면 엔진 기본). 겹치면 리스너를 만들 수 없음
    condition = try(var.rds_nlb.mode, "") != "shared" || length(flatten([
      for k, v in merge(
        { for k, v in var.rds_postgres : k => merge(v, { default_port = 5432 }) },
        { for k, v in var.rds_mysql : k => merge(v, { default_port = 3306 }) },
        { for k, v in var.rds_mariadb : k => merge(v, { default_port = 3306 }) },
        { for k, v in var.aurora_postgres : k => merge(v, { default_port = 5432 }) },
        { for k, v in var.aurora_mysql : k => merge(v, { default_port = 3306 }) },
      ) : [tostring(coalesce(v.port, v.default_port))] if v.nlb != null
      ])) == length(distinct(flatten([
        for k, v in merge(
          { for k, v in var.rds_postgres : k => merge(v, { default_port = 5432 }) },
          { for k, v in var.rds_mysql : k => merge(v, { default_port = 3306 }) },
          { for k, v in var.rds_mariadb : k => merge(v, { default_port = 3306 }) },
          { for k, v in var.aurora_postgres : k => merge(v, { default_port = 5432 }) },
          { for k, v in var.aurora_mysql : k => merge(v, { default_port = 3306 }) },
        ) : [tostring(coalesce(v.port, v.default_port))] if v.nlb != null
    ])))
    error_message = "통합 NLB(shared)에 연결한 DB끼리 리스너 포트(port)가 겹칩니다. DB마다 port를 다르게 지정하세요 (예: app 5432, orders 3306, shop 3307)."
  }
}

variable "aurora_postgres" {
  description = "Aurora PostgreSQL 클러스터 목록 (DB 키 → 설정, deployment/aurora-postgres). 비우면 만들지 않음. 항목은 RDS(rds_postgres 등)와 같은 이름. 클러스터 <접두어>-rds-cl-<엔진 코드>-<DB 키>-01"
  type = map(object({
    engine_version = optional(string, "16")
    instance_class = optional(string, "db.t4g.medium") # Aurora 최소 사양
    serverless_v2 = optional(object({                  # (Aurora 전용) 넣으면 Serverless v2 (instance_class 무시)
      min_acu = number
      max_acu = number
    }))
    storage_type = optional(string, "aurora") # (Aurora 전용) aurora | aurora-iopt1
    db_name      = optional(string)
    username     = optional(string, "dbadmin")
    port         = optional(number)
    parameters = optional(list(object({
      name         = string
      value        = string
      apply_method = optional(string, "pending-reboot")
    })), [])
    multi_az                   = optional(bool) # null이면 operation_mode = "enable"일 때만. true면 다른 AZ에 장애 조치용 읽기 인스턴스
    backup_retention_days      = optional(number, 7)
    performance_insights       = optional(bool, false)
    monitoring_interval        = optional(number, 60)
    auto_minor_version_upgrade = optional(bool, false)
    apply_immediately          = optional(bool, false)
    backup_plans               = optional(list(string), [])
    log_exports                = optional(list(string))
    log_retention_days         = optional(number, 14)
    allowed_cidrs              = optional(list(string))
    snapshot_identifier        = optional(string) # 클러스터 스냅샷 (처음 한 번만)
    project_access             = optional(bool)   # 필수 협의값: 프로젝트 수행자(project_adm, project_dev)가 이 DB에 접근하는지. 비우면 plan에서 막힘
    nlb = optional(object({                       # NLB 연결 (기본 없음). 쓰기 인스턴스만 (쓰기 주소 DNS 기준)
      allowed_cidrs = list(string)
      private_ips   = optional(map(string), {})
    }))
    replicas = optional(map(object({ # 클러스터 안 읽기 인스턴스 (키 → 설정)
      instance_class       = optional(string)
      performance_insights = optional(bool)
    })), {})
  }))
  default = {}

  validation {
    condition     = alltrue([for k, v in var.aurora_postgres : can(regex("^[a-z][a-z0-9]{0,11}$", k))])
    error_message = "aurora_postgres의 키(DB 키)는 소문자로 시작하는 소문자·숫자 12자 이하여야 합니다."
  }
  validation {
    condition     = alltrue([for k, v in var.aurora_postgres : v.backup_retention_days >= 1 && v.backup_retention_days <= 35])
    error_message = "Aurora backup_retention_days는 1~35여야 합니다 (Aurora는 자동 백업을 끌 수 없음)."
  }
  validation {
    condition     = alltrue([for k, v in var.aurora_postgres : v.serverless_v2 == null || try(v.serverless_v2.min_acu >= 0 && v.serverless_v2.max_acu >= v.serverless_v2.min_acu && v.serverless_v2.max_acu <= 256, false)])
    error_message = "serverless_v2는 0 <= min_acu <= max_acu <= 256 이어야 합니다."
  }
}

variable "aurora_mysql" {
  description = "Aurora MySQL 클러스터 목록 (DB 키 → 설정, deployment/aurora-mysql). 비우면 만들지 않음. 항목은 RDS(rds_postgres 등)와 같은 이름. 클러스터 <접두어>-rds-cl-<엔진 코드>-<DB 키>-01"
  type = map(object({
    engine_version = optional(string, "8.0")
    instance_class = optional(string, "db.t4g.medium") # Aurora 최소 사양
    serverless_v2 = optional(object({                  # (Aurora 전용) 넣으면 Serverless v2 (instance_class 무시)
      min_acu = number
      max_acu = number
    }))
    storage_type = optional(string, "aurora") # (Aurora 전용) aurora | aurora-iopt1
    db_name      = optional(string)
    username     = optional(string, "dbadmin")
    port         = optional(number)
    parameters = optional(list(object({
      name         = string
      value        = string
      apply_method = optional(string, "pending-reboot")
    })), [])
    multi_az                   = optional(bool) # null이면 operation_mode = "enable"일 때만. true면 다른 AZ에 장애 조치용 읽기 인스턴스
    backup_retention_days      = optional(number, 7)
    performance_insights       = optional(bool, false)
    monitoring_interval        = optional(number, 60)
    auto_minor_version_upgrade = optional(bool, false)
    apply_immediately          = optional(bool, false)
    backup_plans               = optional(list(string), [])
    log_exports                = optional(list(string))
    log_retention_days         = optional(number, 14)
    allowed_cidrs              = optional(list(string))
    snapshot_identifier        = optional(string) # 클러스터 스냅샷 (처음 한 번만)
    project_access             = optional(bool)   # 필수 협의값: 프로젝트 수행자(project_adm, project_dev)가 이 DB에 접근하는지. 비우면 plan에서 막힘
    nlb = optional(object({                       # NLB 연결 (기본 없음). 쓰기 인스턴스만 (쓰기 주소 DNS 기준)
      allowed_cidrs = list(string)
      private_ips   = optional(map(string), {})
    }))
    replicas = optional(map(object({ # 클러스터 안 읽기 인스턴스 (키 → 설정)
      instance_class       = optional(string)
      performance_insights = optional(bool)
    })), {})
  }))
  default = {}

  validation {
    condition     = alltrue([for k, v in var.aurora_mysql : can(regex("^[a-z][a-z0-9]{0,11}$", k))])
    error_message = "aurora_mysql의 키(DB 키)는 소문자로 시작하는 소문자·숫자 12자 이하여야 합니다."
  }
  validation {
    condition     = alltrue([for k, v in var.aurora_mysql : v.backup_retention_days >= 1 && v.backup_retention_days <= 35])
    error_message = "Aurora backup_retention_days는 1~35여야 합니다 (Aurora는 자동 백업을 끌 수 없음)."
  }
  validation {
    # DB 키는 RDS·Aurora 전체에서 겹치면 안 됨 (다음 단계로 넘기는 값이 DB 키 하나로 묶임)
    condition     = length(concat(keys(var.rds_postgres), keys(var.rds_mysql), keys(var.rds_mariadb), keys(var.aurora_postgres), keys(var.aurora_mysql))) == length(distinct(concat(keys(var.rds_postgres), keys(var.rds_mysql), keys(var.rds_mariadb), keys(var.aurora_postgres), keys(var.aurora_mysql))))
    error_message = "RDS·Aurora 목록 사이에 같은 DB 키가 있습니다. DB 키는 엔진이 달라도 겹치면 안 됩니다."
  }
  validation {
    condition     = alltrue([for k, v in var.aurora_mysql : v.serverless_v2 == null || try(v.serverless_v2.min_acu >= 0 && v.serverless_v2.max_acu >= v.serverless_v2.min_acu && v.serverless_v2.max_acu <= 256, false)])
    error_message = "serverless_v2는 0 <= min_acu <= max_acu <= 256 이어야 합니다."
  }
}


variable "databases_csv" {
  description = "DB 목록 CSV 내용 (테스트용). null이면 src/databases.csv를 읽음 (없으면 CSV DB 없음)"
  type        = string
  default     = null
}

variable "db_placement" {
  description = <<-EOT
    DB 위치 협의값 (필수): 고객과 정한 DB 대역
      routable : 사내망에서 DB에 직접 접속 (DBA 도구 등). 회사 대역 사용
      internal : 내부 대역 100.64.0.0/16 (VPC 안 서버만. 사내망에서는 NLB로). 회사 대역 절약
    실제 DB 서브넷(태그 Use-db 서브넷, 없으면 내부 대역 자동 칸)이 이 값과 다르면 plan에서 이유와 고치는 방법을 보여 주고 막음
  EOT
  type        = string

  validation {
    condition     = contains(["routable", "internal"], var.db_placement)
    error_message = "db_placement는 routable(사내망 직접 접속) 또는 internal(내부 대역 100.64.0.0/16)이어야 합니다."
  }
}

# ── 백업·유지 관리 시간 (고객 협의값, 사이트의 모든 DB 공통) ─────────────
variable "db_windows" {
  description = <<-EOT
    자동 백업 시간·유지 관리 시간 (UTC로 적음. KST = UTC + 9). 비워 두면 기본값, AWS 임의 배정을 막음
      backup      : 매일 자동 백업 (기본 17:00-17:30 UTC = 02:00-02:30 KST)
      maintenance : 매주 유지 관리 (기본 sat:18:00-sat:18:30 UTC = 일요일 03:00-03:30 KST). 백업 시간과 겹치면 안 됨
    Aurora는 클러스터 백업 시간 + 인스턴스 유지 관리 시간에 같은 값을 씀
  EOT
  type = object({
    backup      = optional(string, "17:00-17:30")
    maintenance = optional(string, "sat:18:00-sat:18:30")
  })
  default = {}

  validation {
    condition     = can(regex("^([01][0-9]|2[0-3]):[0-5][0-9]-([01][0-9]|2[0-3]):[0-5][0-9]$", var.db_windows.backup))
    error_message = "db_windows.backup은 hh:mm-hh:mm (UTC) 형식이어야 합니다. 예: 17:00-17:30"
  }
  validation {
    condition     = can(regex("^(mon|tue|wed|thu|fri|sat|sun):([01][0-9]|2[0-3]):[0-5][0-9]-(mon|tue|wed|thu|fri|sat|sun):([01][0-9]|2[0-3]):[0-5][0-9]$", var.db_windows.maintenance))
    error_message = "db_windows.maintenance는 ddd:hh:mm-ddd:hh:mm (UTC) 형식이어야 합니다. 예: sat:18:00-sat:18:30"
  }
}

# ── DB 기본 경보 (사이트의 모든 DB 인스턴스 공통) ─────────────
variable "db_alarms" {
  description = <<-EOT
    DB 인스턴스마다 만드는 기본 CloudWatch 경보. 알림은 02-shared 알림 토픽(alarm_emails가 있을 때)으로 보냄. 토픽이 없으면 경보만 생김
      enabled              : 경보를 만들지 (기본 true)
      cpu_percent          : CPU 사용률이 이 값 이상 15분 (5분 x 3) → 경보
      free_storage_percent : 남은 저장 공간이 할당 크기(allocated_storage)의 이 % 이하 → 경보 (RDS만. Aurora는 저장 공간 자동)
      freeable_memory_mb   : 여유 메모리가 이 MB 이하 15분 → 경보
      connections          : 연결 수가 이 값 이상 → 경보. null이면 만들지 않음 (최대 연결 수가 인스턴스 크기마다 달라 사이트에서 정함)
  EOT
  type = object({
    enabled              = optional(bool, true)
    cpu_percent          = optional(number, 80)
    free_storage_percent = optional(number, 10)
    freeable_memory_mb   = optional(number, 100)
    connections          = optional(number)
  })
  default = {}
}
