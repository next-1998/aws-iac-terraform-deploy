############################################################
# 03-cache 입력
############################################################

variable "kms_key_administrators" {
  description = "캐시 키 관리자 IAM ARN 목록 (비우면 계정 root 정책으로만 관리)"
  type        = list(string)
  default     = []
}

variable "cache_placement" {
  description = <<-EOT
    캐시 위치 협의값 (필수): 고객과 정한 캐시 대역
      routable : 사내망에서 캐시에 직접 접속 (회사 대역 사용)
      internal : 내부 대역 100.64.0.0/16 (VPC 안 서버만 접속. 회사 대역 절약)
    실제 캐시 서브넷(태그 Use-cache 서브넷, 없으면 내부 대역 cache 칸)이 이 값과 다르면 plan에서 이유와 고치는 방법을 보여 주고 막음
  EOT
  type        = string

  validation {
    condition     = contains(["routable", "internal"], var.cache_placement)
    error_message = "cache_placement는 routable(사내망 직접 접속) 또는 internal(내부 대역 100.64.0.0/16)이어야 합니다."
  }
}

variable "cache" {
  description = "캐시 목록 (키 → 설정, deployment/cache-core). 비우면 만들지 않음. 이름 <접두어>-cache-<키>-01"
  type = map(object({
    engine         = optional(string, "valkey") # valkey (Redis 호환) | redis
    engine_version = optional(string)           # 비우면 valkey 8.1 / redis 7.1
    node_type      = optional(string, "cache.t4g.micro")
    port           = optional(number, 6379)
    replicas       = optional(number)   # 복제본 수 0~5. 비우면 operation_mode = "enable"일 때 1 (자동 장애 조치 + Multi-AZ)
    parameters = optional(list(object({ # 엔진 기본값에서 바꿀 값만
      name  = string
      value = string
    })), [])
    backup                     = optional(bool, false)  # 자체 스냅샷 (AWS Backup 미지원). true면 매일
    backup_retention_days      = optional(number, 7)    # 스냅샷 보관 일수 (1~35)
    snapshot_name              = optional(string)       # 처음 만들 때 복원할 스냅샷 (이후 변경 무시)
    allowed_cidrs              = optional(list(string)) # 추가 허용 대역 (기본: 태그 Access-cache 서브넷)
    auto_minor_version_upgrade = optional(bool, false)
    apply_immediately          = optional(bool, false) # 변경을 바로 적용 (기본: 다음 유지 관리 시간)
    log_retention_days         = optional(number, 14)
    project_access             = optional(bool) # 필수 협의값: 프로젝트 수행자(project_adm, project_dev)가 이 캐시에 접근하는지. 비우면 plan에서 막힘
  }))
  default = {}

  validation {
    condition     = alltrue([for k, v in var.cache : can(regex("^[a-z][a-z0-9]{0,11}$", k))])
    error_message = "cache의 키는 소문자로 시작하는 소문자·숫자 12자 이하여야 합니다 (하이픈 불가)."
  }
  validation {
    condition     = alltrue([for k, v in var.cache : contains(["valkey", "redis"], v.engine)])
    error_message = "cache의 engine은 valkey 또는 redis여야 합니다."
  }
  validation {
    condition     = alltrue([for k, v in var.cache : v.replicas == null || (try(v.replicas >= 0 && v.replicas <= 5, false))])
    error_message = "cache의 replicas는 0~5여야 합니다."
  }
  validation {
    condition     = alltrue([for k, v in var.cache : v.backup_retention_days >= 1 && v.backup_retention_days <= 35])
    error_message = "cache의 backup_retention_days는 1~35여야 합니다."
  }
}

# ── 유지 관리·스냅샷 시간 (고객 협의값, 사이트의 모든 캐시 공통) ─────────────
variable "cache_windows" {
  description = <<-EOT
    유지 관리·자동 스냅샷 시간 (UTC로 적음. KST = UTC + 9). ElastiCache는 둘 다 60분 이상이어야 하고 겹치면 안 됨
      snapshot    : 매일 스냅샷 (backup = true일 때. 기본 16:00-17:00 UTC = 01:00-02:00 KST)
      maintenance : 매주 유지 관리 (기본 sat:18:00-sat:19:00 UTC = 일요일 03:00-04:00 KST)
  EOT
  type = object({
    snapshot    = optional(string, "16:00-17:00")
    maintenance = optional(string, "sat:18:00-sat:19:00")
  })
  default = {}

  validation {
    condition     = can(regex("^([01][0-9]|2[0-3]):[0-5][0-9]-([01][0-9]|2[0-3]):[0-5][0-9]$", var.cache_windows.snapshot))
    error_message = "cache_windows.snapshot은 hh:mm-hh:mm (UTC) 형식이어야 합니다. 예: 16:00-17:00"
  }
  validation {
    condition     = can(regex("^(mon|tue|wed|thu|fri|sat|sun):([01][0-9]|2[0-3]):[0-5][0-9]-(mon|tue|wed|thu|fri|sat|sun):([01][0-9]|2[0-3]):[0-5][0-9]$", var.cache_windows.maintenance))
    error_message = "cache_windows.maintenance는 ddd:hh:mm-ddd:hh:mm (UTC) 형식이어야 합니다. 예: sat:18:00-sat:19:00"
  }
}

# ── 캐시 기본 경보 (노드마다) ─────────────
variable "cache_alarms" {
  description = <<-EOT
    캐시 노드마다 만드는 기본 CloudWatch 경보. 알림은 02-shared 알림 토픽(alarm_emails가 있을 때). 토픽이 없으면 경보만 생김
      enabled            : 경보를 만들지 (기본 true)
      engine_cpu_percent : 엔진 CPU가 이 값 이상 15분 (5분 x 3) → 경보
      memory_percent     : 메모리 사용률이 이 값 이상 15분 → 경보
      evictions          : 축출(메모리 부족으로 키 삭제)이 5분에 이 개수 이상, 15분 계속 → 경보
      connections        : 연결 수가 이 값 이상 → 경보. null이면 만들지 않음
  EOT
  type = object({
    enabled            = optional(bool, true)
    engine_cpu_percent = optional(number, 80)
    memory_percent     = optional(number, 80)
    evictions          = optional(number, 1)
    connections        = optional(number)
  })
  default = {}
}
