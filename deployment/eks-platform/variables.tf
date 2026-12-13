############################################################
# eks-platform 입력 (06-eks-pod 기반 구성요소). 단계 루트가 계약·입력 검사를 끝낸 값만 넘김
############################################################

variable "np" {
  description = "이름 접두어 (01-network base.name_prefix)"
  type        = string
}

variable "site" {
  type = string
}

variable "common_tags" {
  type    = map(string)
  default = {}
}

variable "cluster" {
  description = "클러스터 { name, region, vpc_id, endpoint (Karpenter clusterEndpoint) }"
  type = object({
    name     = string
    region   = string
    vpc_id   = string
    endpoint = optional(string)
  })
}

variable "placement" {
  description = "관리용 Pod 배치 { node_selector, tolerations } (eks-k8s-access placement.mgmt)"
  type = object({
    node_selector = map(string)
    tolerations   = list(any)
  })
}

variable "storage" {
  description = <<-EOT
    StorageClass
      gp3 : null이면 안 만듦. { name, default, kms_key_arn, iops, throughput }
      efs : null이면 안 만듦. { name, file_system_id, directory_perms }
  EOT
  type = object({
    gp3 = optional(object({
      name        = string
      default     = bool
      kms_key_arn = string
      iops        = optional(number)
      throughput  = optional(number)
    }))
    efs = optional(object({
      name            = string
      file_system_id  = string
      directory_perms = string
    }))
  })
  default = {}
}

variable "priority_classes" {
  description = "PriorityClass 이름 → 값. 비면 안 만듦"
  type        = map(number)
  default     = {}
}

variable "platform_priority_class" {
  description = "06 구성요소 Pod가 쓸 PriorityClass 이름 (null이면 차트 기본)"
  type        = string
  default     = null
}

variable "pod_security" {
  description = "namespace Pod Security 라벨. null이면 안 붙임. { enforce, warn, namespaces }"
  type = object({
    enforce    = string
    warn       = string
    namespaces = list(string)
  })
  default = null
}

variable "lb_controller" {
  description = <<-EOT
    AWS Load Balancer Controller. null이면 안 만듦
      chart        : { repository (oci://… 또는 null), name (repository가 있을 때) 또는 로컬 .tgz 경로, version }
      image        : 이미지 저장소 (태그 제외)
      image_tag    : 이미지 태그
      replicas, ingress_class, default_ingress_class
  EOT
  type = object({
    chart = object({
      repository = optional(string)
      name       = string
      version    = optional(string)
    })
    image                 = string
    image_tag             = string
    replicas              = number
    ingress_class         = string
    default_ingress_class = bool
  })
  default = null
}

variable "chart_auth" {
  description = "oci 차트 레지스트리 인증 { username, password } (ECR 토큰). null이면 인증 없음"
  type = object({
    username = string
    password = string
  })
  default   = null
  sensitive = true
}

variable "cluster_autoscaler" {
  description = <<-EOT
    Cluster Autoscaler (05-eks-node managed 노드그룹을 min~max 안에서 조정). null이면 안 만듦
      chart     : { repository (oci://… 또는 null), name (차트 이름 또는 로컬 .tgz 경로), version }
      image, image_tag, replicas
  EOT
  type = object({
    chart = object({
      repository = optional(string)
      name       = string
      version    = optional(string)
    })
    image     = string
    image_tag = string
    replicas  = number
  })
  default = null
}

variable "pod_roles" {
  description = "Pod Identity 역할 (eks-pod-roles pod_roles 형식). 키 lbc 등"
  type = map(object({
    policy_arns = optional(list(string), [])
    template    = optional(string)
  }))
  default = {}
}

variable "karpenter" {
  description = <<-EOT
    Karpenter (svc 노드만). null이면 안 만듦. 단계 루트가 계약에서 정한 값을 넘김
      chart, image, image_tag, replicas : 컨트롤러 (Cluster Autoscaler와 같은 형식)
      isolated_vpc       : 폐쇄망이면 true (가격 API 안 부름)
      subnet_ids         : svc 노드 서브넷 (04-eks 칸)
      security_group_ids : 노드 SG (클러스터 SG + 같은 칸 05 노드그룹 SG)
      ami                : { id (custom AMI) 또는 alias (al2023@v<날짜>) } 중 하나
      kms_key_arn, disk_size, metadata_hop_limit, node_tags : EC2NodeClass
      labels, taints, requirements, limits { cpu, memory }, expire_after, consolidation_policy, consolidate_after : NodePool
  EOT
  type = object({
    chart = object({
      repository = optional(string)
      name       = string
      version    = optional(string)
    })
    image              = string
    image_tag          = string
    replicas           = number
    isolated_vpc       = bool
    subnet_ids         = list(string)
    security_group_ids = list(string)
    ami = object({
      id    = optional(string)
      alias = optional(string)
    })
    kms_key_arn        = string
    disk_size          = number
    metadata_hop_limit = number
    node_tags          = map(string)
    labels             = map(string)
    taints = list(object({
      key    = string
      value  = optional(string)
      effect = string
    }))
    requirements = list(object({
      key      = string
      operator = string
      values   = optional(list(string))
    }))
    limits = object({
      cpu    = number
      memory = string
    })
    expire_after         = string
    consolidation_policy = string
    consolidate_after    = string
  })
  default = null
}

variable "istio" {
  description = <<-EOT
    Istio (sidecar + istio-cni). null이면 안 만듦. 단계 루트가 계약·입력 검사를 끝낸 값을 넘김
      charts          : base, cni, istiod, gateway → { repository (oci://… 또는 null), name (차트 이름 또는 로컬 .tgz 경로), version }
      hub, tag        : 이미지 (<레지스트리>/docker-hub/istio, Istio 버전). pilot·proxyv2·install-cni
      istiod_replicas : istiod 개수 (mgmt 배치 = placement)
      ingress_class   : Kubernetes Ingress를 받을 IngressClass 이름 (gateway가 있을 때 만듦)
      strict_mtls     : 메시 전체 PeerAuthentication STRICT
      inject_apps     : 07-eks-app namespace에 sidecar 주입 라벨을 붙이게 할지 (계약 istio.inject_label)
      gateway         : null이면 gateway 없음. { scheme (internal | internet-facing), replicas, max_replicas, autoscaling (HPA), placement (svc) }
                        앞단 NLB는 lb_controller가 만듦 → lb_controller 필요
  EOT
  type = object({
    charts = map(object({
      repository = optional(string)
      name       = string
      version    = optional(string)
    }))
    hub             = string
    tag             = string
    istiod_replicas = number
    ingress_class   = string
    strict_mtls     = bool
    inject_apps     = bool
    gateway = optional(object({
      scheme       = string
      replicas     = number
      max_replicas = number
      autoscaling  = bool
      placement = object({
        node_selector = map(string)
        tolerations   = list(any)
      })
    }))
  })
  default = null
}

variable "kyverno" {
  description = <<-EOT
    Kyverno (규칙 강제 엔진 + 기본 정책). null이면 안 만듦. 단계 루트가 계약·입력 검사를 끝낸 값을 넘김
      chart              : { repository (oci://… 또는 null), name (차트 이름 또는 로컬 .tgz 경로), version }
      image_registry     : 이미지 레지스트리 (<레지스트리>/ghcr, 차트 global.image.registry)
      replicas           : { admission, background, cleanup, reports }
      action             : Audit (리포트만) | Enforce (거부)
      policies           : 켤 기본 정책 (restrict-registries, disallow-latest-tag, require-resources)
      allowed_registries : restrict-registries가 허용할 레지스트리 접두어
      exclude_namespaces : 정책을 적용하지 않을 namespace
  EOT
  type = object({
    chart = object({
      repository = optional(string)
      name       = string
      version    = optional(string)
    })
    image_registry = string
    replicas = object({
      admission  = number
      background = number
      cleanup    = number
      reports    = number
    })
    action             = string
    policies           = list(string)
    allowed_registries = list(string)
    exclude_namespaces = list(string)
  })
  default = null
}

variable "keda" {
  description = <<-EOT
    KEDA (이벤트 기반 Pod 확장). null이면 안 만듦. 단계 루트가 계약·입력 검사를 끝낸 값을 넘김
      chart          : { repository (oci://… 또는 null), name (차트 이름 또는 로컬 .tgz 경로), version }
      image_registry : 이미지 레지스트리 (<레지스트리>/ghcr, 차트 global.image.registry)
      replicas       : { operator, metrics_server, webhooks }
      aws_scalers    : operator 역할이 읽을 AWS 지표 (sqs, cloudwatch, dynamodb, kinesis). 비면 역할 없음
  EOT
  type = object({
    chart = object({
      repository = optional(string)
      name       = string
      version    = optional(string)
    })
    image_registry = string
    replicas = object({
      operator       = number
      metrics_server = number
      webhooks       = number
    })
    aws_scalers = list(string)
  })
  default = null
}
