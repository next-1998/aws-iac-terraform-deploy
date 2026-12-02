############################################################
# 04-eks 입력
############################################################

variable "kms_key_administrators" {
  description = "EKS 키 관리자 IAM ARN 목록 (비우면 계정 root 정책으로만 관리)"
  type        = list(string)
  default     = []
}

variable "eks_cluster" {
  description = <<-EOT
    EKS 클러스터 (프로젝트당 하나). null이면 만들지 않음. 이름 <접두어>-eks-<key>-01
      kubernetes_version     : 필수 협의값. Kubernetes 버전 (예: 1.37). minor를 올리면 업그레이드 (한 번에 1단계, 노드·addon도 따라 올라감)
      service_ipv4_cidr      : 필수 협의값. Service 대역 (사내망·VPC 대역과 겹치면 안 됨. 바꾸면 클러스터 교체)
      support_type           : STANDARD (기본) | EXTENDED (표준 지원 이후 연장, 추가 비용)
      endpoint_public_access : API 공개 (기본 false = private만)
      admin_role_arns        : 클러스터 관리자로 등록할 IAM 역할 (콘솔 관리자 등). Terraform 실행 역할과 EKS 관리 서버(eksadm)는 자동 등록
      backup_plans           : AWS Backup 플랜 (02-shared). 클러스터 상태(Kubernetes 리소스)와 PV를 백업. 예: ["daily"]
      log_retention_days     : CloudWatch 로그 보관 일수 (S3에는 계정 정책대로 장기 보관)
  EOT
  type = object({
    key                    = optional(string, "main")
    kubernetes_version     = string
    service_ipv4_cidr      = string
    support_type           = optional(string, "STANDARD")
    endpoint_public_access = optional(bool, false)
    public_access_cidrs    = optional(list(string), [])
    admin_role_arns        = optional(list(string), [])
    backup_plans           = optional(list(string), [])
    log_retention_days     = optional(number, 14)
  })
  default = null

  validation {
    condition     = var.eks_cluster == null || can(regex("^[a-z][a-z0-9]{0,9}$", var.eks_cluster.key))
    error_message = "eks_cluster.key는 소문자로 시작하는 소문자·숫자 10자 이하여야 합니다."
  }
  validation {
    condition     = var.eks_cluster == null || can(regex("^1\\.[0-9]{2}$", var.eks_cluster.kubernetes_version))
    error_message = "eks_cluster.kubernetes_version은 1.xx 형식이어야 합니다 (예: 1.37)."
  }
}

variable "eks_node_groups" {
  description = <<-EOT
    노드그룹 (키 → 설정). 이름 <접두어>-ng-<키>-01. mgmt 칸 노드그룹이 하나 이상 있어야 함 (시스템 Pod·컨트롤 플레인 ENI)
      slot               : 서브넷 칸 mgmt (/24) | svc1 | svc2 | svc3 (/23, AZ마다). 태그 Use-eks-<키> 서브넷이 있으면 그 서브넷
      instance_types     : 인스턴스 유형 (여러 개면 같은 크기로)
      min_size, desired_size, max_size : 노드 수. max_size는 서브넷 IP로 검사 (VPC CNI 최악 기준)
      disk_size          : 루트 디스크 GB (ebs 키 암호화, 노드와 함께 삭제)
      ami_id             : custom AMI (고객 보안 이미지, 최우선). 비우면 EKS 최적화 AL2023 최신 (AWS가 새 AMI를 내면 apply 때 노드 순차 교체)
      architecture       : x86_64 | arm64 (최적화 AMI 종류. custom AMI면 그 AMI에 맞게)
      capacity_type      : ON_DEMAND | SPOT
      labels, taints     : Kubernetes 라벨·taint (effect: NO_SCHEDULE | NO_EXECUTE | PREFER_NO_SCHEDULE)
      metadata_hop_limit : IMDS hop limit. 2(기본) = Pod가 노드 역할 사용 가능, 1 = Pod는 Pod Identity·IRSA로만 권한 (보안 강화)
      max_unavailable    : 업데이트 때 동시에 교체할 노드 비율 (%)
  EOT
  type = map(object({
    slot               = string
    instance_types     = list(string)
    min_size           = optional(number, 2)
    desired_size       = optional(number, 2)
    max_size           = optional(number, 3)
    disk_size          = optional(number, 50)
    ami_id             = optional(string)
    architecture       = optional(string, "x86_64")
    capacity_type      = optional(string, "ON_DEMAND")
    labels             = optional(map(string), {})
    taints             = optional(list(object({ key = string, value = optional(string), effect = string })), [])
    metadata_hop_limit = optional(number, 2)
    max_unavailable    = optional(number, 33)
  }))
  default = {}

  validation {
    condition     = alltrue([for k, v in var.eks_node_groups : can(regex("^[a-z][a-z0-9]{0,9}$", k))])
    error_message = "eks_node_groups의 키는 소문자로 시작하는 소문자·숫자 10자 이하여야 합니다."
  }
  validation {
    condition     = alltrue([for k, v in var.eks_node_groups : contains(["mgmt", "svc1", "svc2", "svc3"], v.slot)])
    error_message = "eks_node_groups의 slot은 mgmt, svc1, svc2, svc3 중 하나여야 합니다."
  }
  validation {
    condition     = alltrue([for k, v in var.eks_node_groups : v.min_size <= v.desired_size && v.desired_size <= v.max_size && v.max_size >= 1])
    error_message = "eks_node_groups는 min_size <= desired_size <= max_size (max_size >= 1)여야 합니다."
  }
  validation {
    condition     = alltrue([for k, v in var.eks_node_groups : contains(["x86_64", "arm64"], v.architecture) && contains(["ON_DEMAND", "SPOT"], v.capacity_type)])
    error_message = "eks_node_groups의 architecture는 x86_64 또는 arm64, capacity_type은 ON_DEMAND 또는 SPOT이어야 합니다."
  }
  validation {
    condition     = alltrue([for k, v in var.eks_node_groups : v.ami_id == null || can(regex("^ami-[0-9a-f]{8,17}$", coalesce(v.ami_id, "x")))])
    error_message = "eks_node_groups의 ami_id는 ami-로 시작하는 AMI ID여야 합니다."
  }
  validation {
    condition     = alltrue([for k, v in var.eks_node_groups : v.metadata_hop_limit >= 1 && v.metadata_hop_limit <= 2])
    error_message = "eks_node_groups의 metadata_hop_limit은 1 또는 2여야 합니다."
  }
}

variable "eks_log_namespaces" {
  description = "Pod 로그 그룹을 따로 만들 namespace (/<VPC>/eks/<클러스터>/pod/<namespace>). 목록에 없는 namespace는 /pod/_others"
  type        = list(string)
  default     = []

  validation {
    condition     = alltrue([for n in var.eks_log_namespaces : can(regex("^[a-z0-9]([-a-z0-9]{0,61}[a-z0-9])?$", n)) && n != "_others"])
    error_message = "eks_log_namespaces는 Kubernetes namespace 이름(소문자, 숫자, '-', 63자 이하)이어야 합니다."
  }
}

variable "eks_logs_to_opensearch" {
  description = <<-EOT
    Pod 로그를 OpenSearch(03-opensearch 컬렉션)에도 보낼지 (기본 false). 켜면 fluent-bit에 opensearch 출력을 추가
      CloudWatch → S3 보관은 그대로 (출력이 서로 독립이라 OpenSearch가 멈춰도 보관 로그는 유실 없음)
      03-opensearch를 먼저 배포해야 함 (/iac/<site>/03-opensearch/opensearch). fluent-bit addon이 켜져 있어야 함
      노드 로그(kubelet, containerd)는 보내지 않음
  EOT
  type        = bool
  default     = false
}

variable "eks_opensearch_namespaces" {
  description = "OpenSearch로 보낼 namespace (비우면 모든 Pod 로그). eks_logs_to_opensearch = true일 때만"
  type        = list(string)
  default     = []

  validation {
    condition     = alltrue([for n in var.eks_opensearch_namespaces : can(regex("^[a-z0-9]([-a-z0-9]{0,61}[a-z0-9])?$", n))])
    error_message = "eks_opensearch_namespaces는 Kubernetes namespace 이름(소문자, 숫자, '-', 63자 이하)이어야 합니다."
  }
}

variable "eks_addon_configs" {
  description = <<-EOT
    addon별 설정 JSON (addon 이름 → JSON 문자열, aws eks describe-addon-configuration 스키마)
    코드가 정하는 값(fluent-bit의 config·tolerations, amazon-cloudwatch-observability의 containerLogs)은 이 값보다 우선
  EOT
  type        = map(string)
  default     = {}

  validation {
    condition     = alltrue([for k, v in var.eks_addon_configs : can(jsondecode(v))])
    error_message = "eks_addon_configs 값은 JSON 문자열이어야 합니다."
  }
}

variable "eks_addon_policy_arns" {
  description = "addon Pod Identity 역할에 더 붙일 관리형 정책 (역할 키 → ARN 목록). 예: s3csi = [버킷 권한 정책 ARN]. 역할 키는 README"
  type        = map(list(string))
  default     = {}
}
