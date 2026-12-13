############################################################
# 06-eks-pod 입력 (관리용 Pod). EKS 접속 + 기반 구성요소 (README 3·4장, 전부 선택형·기본 꺼짐)
############################################################

variable "eks_pod_enabled" {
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
# 이미지·차트 (README 4장). 경로 규칙은 cicd repo 02-registry와 같음
#   이미지: <image_registry>/ecr-public/eks/aws-load-balancer-controller:<태그> 등
#   차트  : oci = <image_registry>/charts/<차트>:<차트 버전> (ECR OCI), local = 이 단계 charts/<차트>-<차트 버전>.tgz
############################################################

variable "image_registry" {
  description = <<-EOT
    이미지·차트를 둔 레지스트리 (경로 접두어까지). 구성요소를 하나라도 켜면 필수
      예: 같은 계정 ECR "<계정>.dkr.ecr.ap-northeast-2.amazonaws.com/<접두어>"
          (멀티 계정이 되면 DevOps 중앙 ECR cicd 02-registry url_prefix)
    같은 계정·리전 ECR이면 필요한 이미지·차트가 있는지 plan 때 확인하고, 없으면 막음
  EOT
  type        = string
  default     = null

  validation {
    condition     = var.image_registry == null || can(regex("^[a-z0-9.-]+(:[0-9]+)?(/[a-z0-9._/-]+)?$", var.image_registry))
    error_message = "image_registry는 <호스트>[/<경로>] 형식이어야 합니다 (https://·태그 없이)."
  }
}

variable "chart_source" {
  description = "Helm 차트 위치: oci (기본, <image_registry>/charts/<차트>) | local (이 단계 charts/<차트>-<버전>.tgz)"
  type        = string
  default     = "oci"

  validation {
    condition     = contains(["oci", "local"], var.chart_source)
    error_message = "chart_source는 oci 또는 local이어야 합니다."
  }
}

############################################################
# 기반 구성요소 (README 3장, 전부 선택형·기본 꺼짐)
############################################################

variable "storage_classes" {
  description = <<-EOT
    StorageClass
      gp3 : EBS gp3 (00-bootstrap ebs 키 암호화, WaitForFirstConsumer). 05-eks-node aws-ebs-csi-driver 필요
            { enabled, name (기본 gp3), default (기본 StorageClass로 표시, 기본 true), iops, throughput }
      efs : EFS 액세스 포인트 동적 프로비저닝. 02-efs 파일 시스템 + 05-eks-node aws-efs-csi-driver 필요
            { enabled, name (기본 efs), file_system (02-efs 키), directory_perms (기본 700) }
  EOT
  type = object({
    gp3 = optional(object({
      enabled    = optional(bool, false)
      name       = optional(string, "gp3")
      default    = optional(bool, true)
      iops       = optional(number)
      throughput = optional(number)
    }), {})
    efs = optional(object({
      enabled         = optional(bool, false)
      name            = optional(string, "efs")
      file_system     = optional(string)
      directory_perms = optional(string, "700")
    }), {})
  })
  default = {}
}

variable "lb_controller" {
  description = <<-EOT
    AWS Load Balancer Controller + IngressClass (ALB·NLB를 만들고 Pod IP를 대상으로 등록)
      enabled, chart_version (기본 3.7.1), image_tag (기본 v3.7.1), replicas (기본 2),
      ingress_class (기본 alb), default_ingress_class (기본 IngressClass로 표시, 기본 true)
    권한: Pod Identity 역할 <np>-role-podlbc-01 (공식 정책). 폐쇄망 endpoint: ec2, elasticloadbalancing, sts (04-eks 필수 목록에 있음)
  EOT
  type = object({
    enabled               = optional(bool, false)
    chart_version         = optional(string, "3.7.1")
    image_tag             = optional(string, "v3.7.1")
    replicas              = optional(number, 2)
    ingress_class         = optional(string, "alb")
    default_ingress_class = optional(bool, true)
  })
  default = {}

  validation {
    condition     = var.lb_controller.image_tag != "latest" && var.lb_controller.replicas >= 1
    error_message = "lb_controller.image_tag는 latest를 쓸 수 없고, replicas는 1 이상이어야 합니다."
  }
}

variable "priority_classes" {
  description = <<-EOT
    PriorityClass { enabled, classes (이름 → 값) }
      기본 classes: iac-platform (1000000, 06 구성요소가 씀), iac-service-high (100000, 07 앱이 고를 수 있음)
  EOT
  type = object({
    enabled = optional(bool, false)
    classes = optional(map(number), { "iac-platform" = 1000000, "iac-service-high" = 100000 })
  })
  default = {}
}

variable "pod_security" {
  description = <<-EOT
    namespace Pod Security 기본값 { enabled, enforce (기본 baseline), warn (기본 restricted), namespaces }
      namespaces: 라벨을 붙일 이미 있는 namespace (kube-system 등 시스템 namespace는 넣지 않음)
      07-eks-app이 만드는 namespace에도 같은 값을 씀 (계약 platform.pod_security)
  EOT
  type = object({
    enabled    = optional(bool, false)
    enforce    = optional(string, "baseline")
    warn       = optional(string, "restricted")
    namespaces = optional(list(string), [])
  })
  default = {}

  validation {
    condition     = alltrue([for l in [var.pod_security.enforce, var.pod_security.warn] : contains(["privileged", "baseline", "restricted"], l)])
    error_message = "pod_security.enforce·warn은 privileged, baseline, restricted 중 하나여야 합니다."
  }
  validation {
    condition     = length(setintersection(var.pod_security.namespaces, ["kube-system", "kube-public", "kube-node-lease", "default"])) == 0
    error_message = "pod_security.namespaces에 시스템 namespace(kube-system, kube-public, kube-node-lease, default)는 넣지 않습니다."
  }
}

############################################################
# 노드 확장 (README 3장 "노드 확장", 택1, 기본 없음)
############################################################

variable "node_autoscaler" {
  description = <<-EOT
    노드 자동 확장 (사이트마다 하나만)
      null                 : 없음 (05-eks-node 노드그룹 크기 그대로)
      "cluster-autoscaler" : 05 managed 노드그룹(mgmt·svc)을 min~max 안에서 조정 (cluster_autoscaler 설정)
      "karpenter"          : svc 노드를 Karpenter가 띄움 (karpenter 설정). mgmt 노드는 05 노드그룹 그대로
  EOT
  type        = string
  default     = null

  validation {
    condition     = var.node_autoscaler == null || contains(["cluster-autoscaler", "karpenter"], coalesce(var.node_autoscaler, "-"))
    error_message = "node_autoscaler는 null, \"cluster-autoscaler\", \"karpenter\" 중 하나여야 합니다."
  }
}

variable "cluster_autoscaler" {
  description = <<-EOT
    Cluster Autoscaler 설정 (node_autoscaler = "cluster-autoscaler"일 때)
      chart_version (기본 9.61.0), image_tag (기본 v1.37.0: 클러스터 버전과 minor가 같아야 함), replicas (기본 1)
    권한: Pod Identity 역할 <np>-role-podca-01 (이 클러스터 노드그룹 ASG만 크기 조정)
    폐쇄망 endpoint: autoscaling (+ 04-eks 필수 목록의 ec2, eks, sts)
  EOT
  type = object({
    chart_version = optional(string, "9.61.0")
    image_tag     = optional(string, "v1.37.0")
    replicas      = optional(number, 1)
  })
  default = {}

  validation {
    condition     = can(regex("^v[0-9]+[.][0-9]+[.][0-9]+$", var.cluster_autoscaler.image_tag)) && var.cluster_autoscaler.replicas >= 1
    error_message = "cluster_autoscaler.image_tag는 v1.37.0 형식이어야 하고, replicas는 1 이상이어야 합니다."
  }
}

variable "karpenter" {
  description = <<-EOT
    Karpenter 설정 (node_autoscaler = "karpenter"일 때). svc 노드만 띄움, 컨트롤러는 mgmt 노드에서 실행
      chart_version, image_tag (기본 1.15.4: 이미지 ecr-public/karpenter/controller, 차트 charts/karpenter), replicas (기본 2)
      slot        : 노드 서브넷 칸 (04-eks svc1·svc2·svc3, 기본 svc1). 같은 칸 05 노드그룹이 있으면 그 SG·AMI를 따름
      ami_id      : custom AMI (없으면 같은 칸 05 노드그룹의 custom AMI)
      ami_alias   : EKS 최적화 AL2023 고정 (예: al2023@v20251201). 없으면 같은 칸 05 노드그룹 release_version의 날짜
      disk_size (기본 50), metadata_hop_limit (기본 2), labels, taints, node_tags
      requirements: NodePool 조건 (null이면 linux, 같은 칸 노드그룹 아키텍처(기본 amd64), on-demand, c·m·r 5세대 이상)
      limits      : 이 NodePool이 띄울 노드 합계 한도 { cpu (기본 100), memory (기본 400Gi) }
      expire_after (기본 720h), consolidation_policy (기본 WhenEmptyOrUnderutilized), consolidate_after (기본 1m)
    만드는 것: 컨트롤러 Pod Identity 역할 <np>-role-podkarpenter-01, 노드 역할 <np>-role-kpnode-01 + 인스턴스 프로필 <np>-ipf-kpnode-01
      + access entry, 중단 알림 SQS <np>-sqs-karpenter-01 + EventBridge 규칙 5개, EC2NodeClass·NodePool (이름 svc)
    폐쇄망 endpoint: sqs, ssm (+ 04-eks 필수 목록의 ec2, eks, sts 등)
  EOT
  type = object({
    chart_version      = optional(string, "1.15.4")
    image_tag          = optional(string, "1.15.4")
    replicas           = optional(number, 2)
    slot               = optional(string, "svc1")
    ami_id             = optional(string)
    ami_alias          = optional(string)
    disk_size          = optional(number, 50)
    metadata_hop_limit = optional(number, 2)
    labels             = optional(map(string), {})
    taints = optional(list(object({
      key    = string
      value  = optional(string)
      effect = string
    })), [])
    node_tags = optional(map(string), {})
    requirements = optional(list(object({
      key      = string
      operator = string
      values   = optional(list(string))
    })))
    limits = optional(object({
      cpu    = optional(number, 100)
      memory = optional(string, "400Gi")
    }), {})
    expire_after         = optional(string, "720h")
    consolidation_policy = optional(string, "WhenEmptyOrUnderutilized")
    consolidate_after    = optional(string, "1m")
  })
  default = {}

  validation {
    condition     = can(regex("^[0-9]+[.][0-9]+[.][0-9]+$", var.karpenter.image_tag)) && var.karpenter.replicas >= 1
    error_message = "karpenter.image_tag는 1.15.4 형식(v 없음)이어야 하고, replicas는 1 이상이어야 합니다."
  }
  validation {
    condition     = contains(["svc1", "svc2", "svc3"], var.karpenter.slot)
    error_message = "karpenter.slot은 svc1, svc2, svc3 중 하나입니다 (Karpenter는 svc 노드만, mgmt 칸은 05 노드그룹)."
  }
  validation {
    condition     = var.karpenter.ami_id == null || var.karpenter.ami_alias == null
    error_message = "karpenter.ami_id와 ami_alias는 하나만 넣습니다."
  }
  validation {
    condition     = var.karpenter.ami_alias == null || can(regex("^al2023@v[0-9]{8}$", coalesce(var.karpenter.ami_alias, "-")))
    error_message = "karpenter.ami_alias는 al2023@v<날짜 8자리> 형식입니다 (latest는 노드가 예고 없이 바뀌어 쓰지 않음)."
  }
  validation {
    condition     = var.karpenter.ami_id == null || can(regex("^ami-[0-9a-f]+$", coalesce(var.karpenter.ami_id, "-")))
    error_message = "karpenter.ami_id는 ami-로 시작해야 합니다."
  }
  validation {
    condition     = var.karpenter.metadata_hop_limit >= 1 && var.karpenter.metadata_hop_limit <= 2
    error_message = "karpenter.metadata_hop_limit은 1 또는 2입니다."
  }
  validation {
    condition     = contains(["WhenEmptyOrUnderutilized", "WhenEmpty"], var.karpenter.consolidation_policy)
    error_message = "karpenter.consolidation_policy는 WhenEmptyOrUnderutilized 또는 WhenEmpty입니다."
  }
  validation {
    condition     = alltrue([for t in var.karpenter.taints : contains(["NoSchedule", "PreferNoSchedule", "NoExecute"], t.effect)])
    error_message = "karpenter.taints effect는 NoSchedule, PreferNoSchedule, NoExecute 중 하나입니다."
  }
}

############################################################
# L7 입구 Istio (README 3장 "Istio", 선택형·기본 꺼짐). 사이트 L7 입구 = ALB만(기본) 또는 Istio
############################################################

variable "istio" {
  description = <<-EOT
    Istio 서비스 메시 (sidecar + istio-cni) + ingress gateway (앞단 NLB)
      enabled, version (기본 1.32.1: 차트·이미지 같은 버전. 지원 Kubernetes 1.33~1.37), istiod_replicas (기본 2, mgmt 노드)
      strict_mtls           : 메시 전체 mTLS STRICT (기본 false = PERMISSIVE, 평문도 받음)
      inject_app_namespaces : 07-eks-app namespace에 sidecar 주입 라벨 (기본 true)
      ingress_class         : Kubernetes Ingress를 gateway가 받을 IngressClass (기본 istio). 07-eks-app Ingress가 이것을 씀
      gateway               : { enabled (기본 true), scheme (internal 기본 | internet-facing: 폐쇄망 불가), replicas (기본 2), max_replicas (기본 5) }
                              svc 노드에 배치, 앞단 NLB <np>-nlb-istio-01 (대상 = Pod IP)은 lb_controller가 만듦 → lb_controller 필요
    이미지: <image_registry>/docker-hub/istio/{pilot,proxyv2,install-cni}:<version>
    차트  : <image_registry>/charts/{base,cni,istiod,gateway}:<version> (chart_source = local이면 charts/<차트>-<version>.tgz)
  EOT
  type = object({
    enabled               = optional(bool, false)
    version               = optional(string, "1.32.1")
    istiod_replicas       = optional(number, 2)
    strict_mtls           = optional(bool, false)
    inject_app_namespaces = optional(bool, true)
    ingress_class         = optional(string, "istio")
    gateway = optional(object({
      enabled      = optional(bool, true)
      scheme       = optional(string, "internal")
      replicas     = optional(number, 2)
      max_replicas = optional(number, 5)
    }), {})
  })
  default = {}

  validation {
    condition     = can(regex("^[0-9]+[.][0-9]+[.][0-9]+$", var.istio.version)) && var.istio.istiod_replicas >= 1
    error_message = "istio.version은 1.32.1 형식(v 없음)이어야 하고, istiod_replicas는 1 이상이어야 합니다."
  }
  validation {
    condition     = contains(["internal", "internet-facing"], var.istio.gateway.scheme)
    error_message = "istio.gateway.scheme은 internal 또는 internet-facing입니다."
  }
  validation {
    condition     = var.istio.gateway.replicas >= 1 && var.istio.gateway.max_replicas >= var.istio.gateway.replicas
    error_message = "istio.gateway.replicas는 1 이상, max_replicas는 replicas 이상이어야 합니다."
  }
  validation {
    condition     = var.istio.ingress_class != "alb"
    error_message = "istio.ingress_class는 LB Controller의 alb와 달라야 합니다."
  }
}

############################################################
# 운영: Kyverno (README 3장, 선택형·기본 꺼짐)
############################################################

variable "kyverno" {
  description = <<-EOT
    Kyverno 규칙 강제 엔진 (컨트롤러 4종 mgmt 배치) + 기본 정책 (ValidatingPolicy, Kyverno 1.20부터 ClusterPolicy는 실행 안 됨)
      enabled, chart_version (기본 3.10.0), image_tag (기본 v1.20.0: 그 차트의 appVersion과 같아야 함)
      replicas           : { admission (기본 3), background (2), cleanup (2), reports (2) }
      action             : Audit (기본, 위반을 리포트만) | Enforce (거부). 처음엔 Audit로 리포트를 보고 Enforce로
      policies           : 켤 기본 정책 (기본 셋 다)
                           restrict-registries : 이미지는 image_registry(+ allowed_registries)에서만
                           disallow-latest-tag : 태그 없음·latest 금지
                           require-resources   : cpu·memory requests와 memory limit 필수
      allowed_registries : image_registry 말고 더 허용할 레지스트리 접두어 (예: "<계정>.dkr.ecr.<리전>.amazonaws.com/<접두어>")
      exclude_namespaces : 정책을 적용하지 않을 namespace 추가 (시스템·addon namespace는 코드가 기본 제외)
    이미지: <image_registry>/ghcr/kyverno/{kyverno,kyvernopre,background-controller,cleanup-controller,reports-controller,kyverno-cli,readiness-checker}:<image_tag>
    차트  : <image_registry>/charts/kyverno:<chart_version>
  EOT
  type = object({
    enabled       = optional(bool, false)
    chart_version = optional(string, "3.10.0")
    image_tag     = optional(string, "v1.20.0")
    replicas = optional(object({
      admission  = optional(number, 3)
      background = optional(number, 2)
      cleanup    = optional(number, 2)
      reports    = optional(number, 2)
    }), {})
    action             = optional(string, "Audit")
    policies           = optional(list(string), ["restrict-registries", "disallow-latest-tag", "require-resources"])
    allowed_registries = optional(list(string), [])
    exclude_namespaces = optional(list(string), [])
  })
  default = {}

  validation {
    condition     = can(regex("^v[0-9]+[.][0-9]+[.][0-9]+$", var.kyverno.image_tag)) && can(regex("^[0-9]+[.][0-9]+[.][0-9]+$", var.kyverno.chart_version))
    error_message = "kyverno.image_tag는 v1.20.0 형식, chart_version은 3.10.0 형식이어야 합니다."
  }
  validation {
    condition     = contains(["Audit", "Enforce"], var.kyverno.action)
    error_message = "kyverno.action은 Audit 또는 Enforce입니다."
  }
  validation {
    condition     = length(setsubtract(var.kyverno.policies, ["restrict-registries", "disallow-latest-tag", "require-resources"])) == 0
    error_message = "kyverno.policies는 restrict-registries, disallow-latest-tag, require-resources 중에서 고릅니다."
  }
  validation {
    condition     = alltrue([for r in var.kyverno.allowed_registries : can(regex("^[a-z0-9.-]+(:[0-9]+)?(/[a-z0-9._/-]+)?$", r)) && !endswith(r, "/")])
    error_message = "kyverno.allowed_registries는 <호스트>[/<경로>] 형식입니다 (https://·끝 / 없이)."
  }
  validation {
    condition     = alltrue([for n in values(var.kyverno.replicas) : n >= 1])
    error_message = "kyverno.replicas는 모두 1 이상이어야 합니다."
  }
}

############################################################
# 운영: KEDA (README 3장, 선택형·기본 꺼짐)
############################################################

variable "keda" {
  description = <<-EOT
    KEDA 이벤트 기반 Pod 확장 엔진 (operator·metrics server·webhooks mgmt 배치). ScaledObject는 앱과 함께 CI/CD가 올림
      enabled, chart_version (기본 2.21.1), image_tag (기본 2.21.1: 그 차트의 appVersion과 같아야 함)
      replicas    : { operator (기본 2), metrics_server (기본 1), webhooks (기본 1) } (operator·metrics server는 한 개만 일하고 나머지는 대기)
      aws_scalers : operator가 읽을 AWS 지표 (기본 없음 = IAM 역할 없음). sqs, cloudwatch, dynamodb, kinesis
                    → Pod Identity 역할 <np>-role-podkeda-01 (이 계정·리전 읽기만). 앱 TriggerAuthentication: podIdentity.provider = aws
                    폐쇄망 endpoint: sqs → sqs, cloudwatch → monitoring, kinesis → kinesis-streams, dynamodb → gateway dynamodb
    이미지: <image_registry>/ghcr/kedacore/{keda,keda-metrics-apiserver,keda-admission-webhooks}:<image_tag>
    차트  : <image_registry>/charts/keda:<chart_version>
  EOT
  type = object({
    enabled       = optional(bool, false)
    chart_version = optional(string, "2.21.1")
    image_tag     = optional(string, "2.21.1")
    replicas = optional(object({
      operator       = optional(number, 2)
      metrics_server = optional(number, 1)
      webhooks       = optional(number, 1)
    }), {})
    aws_scalers = optional(list(string), [])
  })
  default = {}

  validation {
    condition     = can(regex("^[0-9]+[.][0-9]+[.][0-9]+$", var.keda.image_tag)) && can(regex("^[0-9]+[.][0-9]+[.][0-9]+$", var.keda.chart_version))
    error_message = "keda.image_tag·chart_version은 2.21.1 형식(v 없음)이어야 합니다."
  }
  validation {
    condition     = length(setsubtract(var.keda.aws_scalers, ["sqs", "cloudwatch", "dynamodb", "kinesis"])) == 0
    error_message = "keda.aws_scalers는 sqs, cloudwatch, dynamodb, kinesis 중에서 고릅니다."
  }
  validation {
    condition     = alltrue([for n in values(var.keda.replicas) : n >= 1])
    error_message = "keda.replicas는 모두 1 이상이어야 합니다."
  }
}
