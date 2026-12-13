############################################################
# Istio (06-eks-pod istio, sidecar + istio-cni). 사이트 L7 입구를 Istio로 고를 때 (README 3장 "Istio")
#   설치 순서: base (CRD, istio-system 생성) → cni (DaemonSet, 모든 노드) → istiod (mgmt) → gateway (svc, 앞단 NLB)
#     순서는 앞 릴리스의 namespace 값을 넘겨 받는 것으로 정함 (depends_on 없음)
#   istio-cni: 앱 Pod에 NET_ADMIN이 없어도 트래픽을 sidecar로 돌림 → 07 namespace Pod Security baseline 통과
#   gateway 앞단 NLB: AWS Load Balancer Controller가 만듦 (대상 = Pod IP). 지울 때 NLB가 남지 않게 LB Controller보다 먼저 지워짐
#   Kubernetes Ingress(ingressClassName istio)도 gateway가 받음 → 07-eks-app Ingress가 그대로 씀
#   메시 전체 mTLS STRICT: 이 폴더 charts/istio-mesh (PeerAuthentication. CRD가 plan 때 없으므로 kubernetes_manifest를 쓰지 않음)
############################################################

locals {
  istio_on       = var.istio != null
  istio_gw_on    = local.istio_on && try(var.istio.gateway != null, false)
  istio_gw_name  = "istio-ingressgateway"   # Service 이름 = meshConfig.ingressService, 라벨 istio=ingressgateway
  istio_nlb_name = "${var.np}-nlb-istio-01" # 이름 규칙 <np>-<종류>-<이름>-NN (NLB 이름 32자 이내: 단계 루트가 확인)

  istio_global = {
    hub               = try(var.istio.hub, null)
    tag               = try(var.istio.tag, null)
    priorityClassName = coalesce(var.platform_priority_class, "system-cluster-critical")
  }

  # gateway 앞단 NLB (LB Controller 주석)
  istio_gw_annotations = local.istio_gw_on ? merge({
    "service.beta.kubernetes.io/aws-load-balancer-type"                 = "external"
    "service.beta.kubernetes.io/aws-load-balancer-nlb-target-type"      = "ip"
    "service.beta.kubernetes.io/aws-load-balancer-scheme"               = var.istio.gateway.scheme
    "service.beta.kubernetes.io/aws-load-balancer-name"                 = local.istio_nlb_name
    "service.beta.kubernetes.io/aws-load-balancer-healthcheck-protocol" = "http"
    "service.beta.kubernetes.io/aws-load-balancer-healthcheck-port"     = "15021"
    "service.beta.kubernetes.io/aws-load-balancer-healthcheck-path"     = "/healthz/ready"
    # NLB를 만들고 지우는 LB Controller (값 참조로 순서: 만들 때는 LB Controller 다음, 지울 때는 먼저)
    "iac/lb-controller" = try(helm_release.lbc[0].name, "")
    }, length(var.common_tags) == 0 ? {} : {
    "service.beta.kubernetes.io/aws-load-balancer-additional-resource-tags" = join(",", [for k, v in var.common_tags : "${k}=${v}"])
  }) : {}

  istio_charts = local.istio_on ? var.istio.charts : {}
}

resource "helm_release" "istio_base" {
  count = local.istio_on ? 1 : 0

  name                = "istio-base"
  namespace           = "istio-system"
  create_namespace    = true
  repository          = local.istio_charts.base.repository
  chart               = local.istio_charts.base.name
  version             = local.istio_charts.base.version
  repository_username = local.istio_charts.base.repository == null ? null : try(var.chart_auth.username, null)
  repository_password = local.istio_charts.base.repository == null ? null : try(var.chart_auth.password, null)
  wait                = true
  timeout             = 600

  values = [yamlencode({
    defaultRevision = "default"
  })]
}

# istio-cni: 노드마다 (taint 무시: 모든 노드의 Pod에 필요)
resource "helm_release" "istio_cni" {
  count = local.istio_on ? 1 : 0

  name                = "istio-cni"
  namespace           = helm_release.istio_base[0].namespace # base 다음
  repository          = local.istio_charts.cni.repository
  chart               = local.istio_charts.cni.name
  version             = local.istio_charts.cni.version
  repository_username = local.istio_charts.cni.repository == null ? null : try(var.chart_auth.username, null)
  repository_password = local.istio_charts.cni.repository == null ? null : try(var.chart_auth.password, null)
  wait                = true
  timeout             = 600

  values = [yamlencode({
    global = local.istio_global # priorityClassName은 차트가 system-node-critical 고정
    # AWS VPC CNI 뒤에 연결 (chained), kube-system은 제외 (차트 기본)
    chained = true
  })]
}

resource "helm_release" "istiod" {
  count = local.istio_on ? 1 : 0

  name                = "istiod"
  namespace           = helm_release.istio_cni[0].namespace # cni 다음
  repository          = local.istio_charts.istiod.repository
  chart               = local.istio_charts.istiod.name
  version             = local.istio_charts.istiod.version
  repository_username = local.istio_charts.istiod.repository == null ? null : try(var.chart_auth.username, null)
  repository_password = local.istio_charts.istiod.repository == null ? null : try(var.chart_auth.password, null)
  wait                = true
  timeout             = 600

  values = [yamlencode({
    global = merge(local.istio_global, {
      istioNamespace = helm_release.istio_cni[0].namespace
    })
    replicaCount     = var.istio.istiod_replicas
    autoscaleEnabled = false # 개수 고정 (replicaCount)
    nodeSelector     = var.placement.node_selector
    tolerations      = var.placement.tolerations
    cni              = { enabled = true } # 앱 Pod에 istio-init(NET_ADMIN) 대신 istio-cni
    meshConfig = {
      # Kubernetes Ingress (ingressClassName = istio)를 gateway(istio=ingressgateway)가 받음
      ingressControllerMode = "STRICT"
      ingressClass          = var.istio.ingress_class
      ingressService        = local.istio_gw_name
      ingressSelector       = trimprefix(local.istio_gw_name, "istio-")
      accessLogFile         = "/dev/stdout"
    }
  })]
}

# gateway (svc 노드, 트래픽이 지나감). 이미지·설정은 istiod injection(template gateway)이 넣음
resource "helm_release" "istio_gateway" {
  count = local.istio_gw_on ? 1 : 0

  name                = local.istio_gw_name
  namespace           = helm_release.istiod[0].namespace # istiod 다음 (injection webhook 필요)
  repository          = local.istio_charts.gateway.repository
  chart               = local.istio_charts.gateway.name
  version             = local.istio_charts.gateway.version
  repository_username = local.istio_charts.gateway.repository == null ? null : try(var.chart_auth.username, null)
  repository_password = local.istio_charts.gateway.repository == null ? null : try(var.chart_auth.password, null)
  wait                = true
  timeout             = 900 # NLB 생성 대기

  values = [yamlencode({
    replicaCount = var.istio.gateway.replicas
    autoscaling = {
      enabled     = var.istio.gateway.autoscaling # HPA: metrics-server addon이 있을 때만
      minReplicas = var.istio.gateway.replicas
      maxReplicas = var.istio.gateway.max_replicas
    }
    podDisruptionBudget = { minAvailable = 1 }
    service = {
      type        = "LoadBalancer"
      annotations = local.istio_gw_annotations
    }
    nodeSelector      = var.istio.gateway.placement.node_selector
    tolerations       = var.istio.gateway.placement.tolerations
    priorityClassName = coalesce(var.platform_priority_class, "system-cluster-critical")
  })]
}

# IngressClass istio (Kubernetes Ingress를 Istio가 받음. 07-eks-app이 씀)
resource "kubernetes_ingress_class_v1" "istio" {
  count = local.istio_gw_on ? 1 : 0

  metadata {
    name = var.istio.ingress_class
  }
  spec {
    controller = "istio.io/ingress-controller"
  }
}

# 메시 전체 mTLS STRICT (istio-system = 메시 루트 namespace)
resource "helm_release" "istio_mesh" {
  count = local.istio_on && try(var.istio.strict_mtls, false) ? 1 : 0

  name      = "istio-mesh"
  namespace = helm_release.istiod[0].namespace # istiod(CRD·webhook) 다음
  chart     = "${path.module}/charts/istio-mesh"
  wait      = true
  timeout   = 300

  values = [yamlencode({
    strictMtls = true
  })]
}
