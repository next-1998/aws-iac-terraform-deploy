############################################################
# 07-eks-app 입력 (서비스용 Pod, 보조 배포). EKS 접속 + 앱(apps)
############################################################

variable "eks_app_enabled" {
  description = "이 단계를 켬. true면 04-eks·05-eks-node 계약을 읽고 클러스터 접속을 확인함 (plan 때 API 서버 버전 조회)"
  type        = bool
  default     = false
}

variable "eks_exec_role_arn" {
  description = <<-EOT
    Kubernetes 토큰을 받을 때 assume할 역할 (aws eks get-token --role-arn). null(기본값)이면 Terraform 실행 자격 증명 그대로.
    실행 주체가 클러스터 관리자로 등록되지 않았을 때만 씀 (eksadm에서 실행하면 필요 없음: eksadm 역할은 04-eks가 관리자로 등록)
  EOT
  type        = string
  default     = null
}

############################################################
# 앱 (README 3장). 보조 배포: 앱 배포의 기본은 CI/CD, 이 단계는 이미 만들어진 이미지를 바로 올릴 때만
#   한 앱은 07 또는 CI/CD 한쪽만 관리 (둘이 관리하면 서로 덮어씀)
############################################################

variable "image_registry" {
  description = <<-EOT
    앱 이미지를 둔 레지스트리 (경로 접두어까지). null(기본값)이면 이 계정 ECR + app_repository_prefix
      "<이 계정>.dkr.ecr.<리전>.amazonaws.com/svc" → 저장소 svc/app/<서비스>/<이름>
      앱 이미지는 각 서비스 계정에 둠 (사용자 결정 2026-12-17). 06 관리용 이미지 레지스트리(CI/CD 구성이면 DevOps 중앙 ECR mgmt/)를 따라가지 않음
    같은 리전 ECR(같은 계정 또는 다른 계정)이면 앱 이미지가 있는지 plan 때 확인하고, 없으면 막음
  EOT
  type        = string
  default     = null

  validation {
    condition     = var.image_registry == null || can(regex("^[a-z0-9.-]+(:[0-9]+)?(/[a-z0-9._/-]+)?$", var.image_registry))
    error_message = "image_registry는 <호스트>[/<경로>] 형식이어야 합니다 (https://·태그 없이)."
  }
}

variable "app_repository_prefix" {
  description = "image_registry가 null일 때 이 계정 ECR 저장소 이름 앞부분 (기본 svc = 서비스 앱, 관리용 mgmt와 짝, 사용자 결정 2026-12-17)"
  type        = string
  default     = "svc"
  nullable    = false

  validation {
    condition     = can(regex("^[a-z0-9]+([._-][a-z0-9]+)*$", var.app_repository_prefix))
    error_message = "app_repository_prefix는 소문자·숫자로 시작·끝나고 . _ - 만 쓸 수 있습니다 (/ 없이)."
  }
}

variable "apps" {
  description = <<-EOT
    앱 (이름 → 값). 이름은 Deployment·Service·Ingress 이름 (소문자로 시작, 소문자·숫자·-, 40자 이하)
      namespace    : 넣을 namespace. 이 단계가 만듦 (시스템 namespace 안 됨, 다른 곳에서 이미 만든 namespace면 apply 실패)
      image        : 레지스트리 아래 "app/<서비스>/<이름>:<태그>" (태그 필수, latest 안 됨)
      replicas     : 개수 (기본 2). 2 이상이면 PDB(한 번에 하나씩만 중단)도 만듦
      cpu, memory  : requests (필수, 예: "250m", "512Mi")
      cpu_limit    : 넣을 때만 (기본 없음)
      memory_limit : 기본 = memory
      port         : 컨테이너 포트. 넣으면 Service(ClusterIP) 만듦
      ingress      : { host (선택), path (기본 "/"), scheme (기본 "internal") }. port 필요, 06 LB Controller(IngressClass) 필요
                     HTTP(80)만. 폐쇄망 사이트는 internet-facing 안 됨
      env          : 환경 변수 (비밀값은 넣지 않음)
      run_as_root  : root로 실행 허용 (기본 false: runAsNonRoot). 06 Pod Security restricted면 true 안 됨
  EOT
  type = map(object({
    namespace    = string
    image        = string
    replicas     = optional(number, 2)
    cpu          = string
    memory       = string
    cpu_limit    = optional(string)
    memory_limit = optional(string)
    port         = optional(number)
    ingress = optional(object({
      host   = optional(string)
      path   = optional(string, "/")
      scheme = optional(string, "internal")
    }))
    env         = optional(map(string), {})
    run_as_root = optional(bool, false)
  }))
  default = {}

  validation {
    condition     = alltrue([for k, a in var.apps : can(regex("^[a-z]([-a-z0-9]{0,38}[a-z0-9])?$", k))])
    error_message = "앱 이름은 소문자로 시작하고 소문자·숫자·-만, 40자 이하여야 합니다 (끝은 소문자·숫자)."
  }
  validation {
    condition     = alltrue([for k, a in var.apps : can(regex("^[a-z0-9]([-a-z0-9]{0,61}[a-z0-9])?$", a.namespace)) && !contains(["default", "kube-system", "kube-public", "kube-node-lease"], a.namespace)])
    error_message = "namespace는 k8s 이름 규칙(소문자·숫자·-, 63자 이하)이어야 하고 시스템 namespace(default, kube-system, kube-public, kube-node-lease)는 안 됩니다."
  }
  validation {
    condition     = alltrue([for k, a in var.apps : can(regex("^app/[a-z0-9]+([._/-][a-z0-9]+)*:[A-Za-z0-9_][A-Za-z0-9._-]{0,127}$", a.image)) && !endswith(a.image, ":latest")])
    error_message = "image는 레지스트리 아래 \"app/<서비스>/<이름>:<태그>\" 형식이어야 합니다 (태그 필수, latest 안 됨, 레지스트리 주소는 image_registry로)."
  }
  validation {
    condition     = alltrue([for k, a in var.apps : a.replicas >= 1 && floor(a.replicas) == a.replicas])
    error_message = "replicas는 1 이상 정수여야 합니다."
  }
  validation {
    condition = alltrue([for k, a in var.apps : alltrue([
      for c in compact([a.cpu, a.cpu_limit]) : can(regex("^([0-9]+m|[0-9]+([.][0-9]+)?)$", c))
      ]) && alltrue([
      for m in compact([a.memory, a.memory_limit]) : can(regex("^[0-9]+(Ki|Mi|Gi|Ti|k|M|G|T)?$", m))
    ])])
    error_message = "cpu는 \"250m\" 또는 \"0.5\", memory는 \"512Mi\"·\"1Gi\" 형식이어야 합니다."
  }
  validation {
    condition     = alltrue([for k, a in var.apps : a.port == null || try(a.port >= 1 && a.port <= 65535 && floor(a.port) == a.port, false)])
    error_message = "port는 1~65535 정수여야 합니다."
  }
  validation {
    condition = alltrue([for k, a in var.apps : a.ingress == null || (
      a.port != null && contains(["internal", "internet-facing"], try(a.ingress.scheme, "")) && startswith(try(a.ingress.path, ""), "/")
    )])
    error_message = "ingress는 port가 있어야 하고, scheme은 internal 또는 internet-facing, path는 /로 시작해야 합니다."
  }
}
