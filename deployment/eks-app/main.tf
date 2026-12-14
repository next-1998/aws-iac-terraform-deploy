############################################################
# eks-app (07-eks-app): 이미 만들어진 이미지를 EKS에 바로 올리는 보조 배포
#   앱 배포의 기본은 CI/CD입니다. 이 조합은 앱마다 namespace, Deployment, Service, Ingress(선택), PDB만 만듭니다
#   입력 검사·이미지 확인은 단계 루트가 하고, 여기는 받은 값 그대로 만듭니다
#   kubernetes provider는 단계 루트가 넘김 (04-eks 주소·CA + aws eks get-token)
############################################################

locals {
  # 앱 Pod·Service·PDB가 공통으로 쓰는 라벨 (selector는 name만)
  labels = { for k, a in var.apps : k => {
    "app.kubernetes.io/name"       = k
    "app.kubernetes.io/managed-by" = "terraform-07-eks-app"
  } }

  # 컨테이너 값 (리소스와 출력 settings가 같이 씀)
  containers = { for k, a in var.apps : k => {
    image = a.image
    requests = {
      cpu    = a.cpu
      memory = a.memory
    }
    # memory limit 기본 = requests (메모리 초과 시 다른 Pod 영향 방지), cpu limit은 넣을 때만 (기본 없음: 스로틀 방지)
    limits = merge(
      { memory = coalesce(a.memory_limit, a.memory) },
      a.cpu_limit == null ? {} : { cpu = a.cpu_limit },
    )
    run_as_non_root = !a.run_as_root
  } }

  with_port    = { for k, a in var.apps : k => a if a.port != null }
  with_ingress = { for k, a in var.apps : k => a if a.port != null && a.ingress != null }
  # PDB: 두 개 이상일 때만 (하나면 노드 교체 때 PDB가 drain을 막음)
  with_pdb = { for k, a in var.apps : k => a if a.replicas >= 2 }

  # ALB 주석은 IngressClass alb(LB Controller)일 때만. Istio(istio)면 앞단 NLB는 06 gateway가 가짐
  ingress_annotations = { for k, a in local.with_ingress : k => var.ingress_alb ? {
    "alb.ingress.kubernetes.io/scheme"      = a.ingress.scheme
    "alb.ingress.kubernetes.io/target-type" = "ip"
  } : {} }
}

# ── namespace (앱이 쓰는 것만, Pod Security 라벨은 단계 루트가 06 값으로 넘김) ──
resource "kubernetes_namespace_v1" "this" {
  for_each = var.namespaces

  metadata {
    name   = each.key
    labels = merge(each.value, { "app.kubernetes.io/managed-by" = "terraform-07-eks-app" })
  }
}

# ── Deployment ─────────────────────────────────────────────
resource "kubernetes_deployment_v1" "this" {
  for_each = var.apps

  metadata {
    name      = each.key
    namespace = kubernetes_namespace_v1.this[each.value.namespace].metadata[0].name
    labels    = local.labels[each.key]
  }

  spec {
    replicas = each.value.replicas

    selector {
      match_labels = { "app.kubernetes.io/name" = each.key }
    }

    template {
      metadata {
        labels = local.labels[each.key]
      }

      spec {
        # 서비스용 배치 (관리 노드가 따로 있으면 svc 노드에만)
        node_selector = var.placement.node_selector

        dynamic "toleration" {
          for_each = var.placement.tolerations
          content {
            key      = try(toleration.value.key, null)
            operator = try(toleration.value.operator, null)
            value    = try(toleration.value.value, null)
            effect   = try(toleration.value.effect, null)
          }
        }

        security_context {
          run_as_non_root = local.containers[each.key].run_as_non_root
          seccomp_profile {
            type = "RuntimeDefault"
          }
        }

        container {
          name  = each.key
          image = each.value.image

          dynamic "port" {
            for_each = each.value.port == null ? [] : [each.value.port]
            content {
              name           = "http"
              container_port = port.value
              protocol       = "TCP"
            }
          }

          dynamic "env" {
            for_each = each.value.env
            content {
              name  = env.key
              value = env.value
            }
          }

          resources {
            requests = local.containers[each.key].requests
            limits   = local.containers[each.key].limits
          }

          security_context {
            # Pod 수준과 같은 값을 컨테이너에도: provider가 빠진 값을 false로 채워 Pod 값을 덮음 (2026-12-14 실계정 확인)
            run_as_non_root            = local.containers[each.key].run_as_non_root
            allow_privilege_escalation = false
            capabilities {
              drop = ["ALL"]
            }
          }
        }
      }
    }
  }
}

# ── Service (포트가 있는 앱) ─────────────────────────────────
resource "kubernetes_service_v1" "this" {
  for_each = local.with_port

  metadata {
    name      = each.key
    namespace = kubernetes_deployment_v1.this[each.key].metadata[0].namespace
    labels    = local.labels[each.key]
  }

  spec {
    type     = "ClusterIP"
    selector = { "app.kubernetes.io/name" = each.key }

    port {
      name        = "http"
      port        = each.value.port
      target_port = each.value.port
      protocol    = "TCP"
    }
  }
}

# ── Ingress (06 IngressClass = AWS Load Balancer Controller ALB) ──
resource "kubernetes_ingress_v1" "this" {
  for_each = local.with_ingress

  metadata {
    name        = each.key
    namespace   = kubernetes_service_v1.this[each.key].metadata[0].namespace
    labels      = local.labels[each.key]
    annotations = local.ingress_annotations[each.key]
  }

  spec {
    ingress_class_name = var.ingress_class

    rule {
      host = each.value.ingress.host
      http {
        path {
          path      = each.value.ingress.path
          path_type = "Prefix"
          backend {
            service {
              name = kubernetes_service_v1.this[each.key].metadata[0].name
              port {
                number = each.value.port
              }
            }
          }
        }
      }
    }
  }
}

# ── PodDisruptionBudget (두 개 이상인 앱: 노드 교체 때 한 번에 하나씩만) ──
resource "kubernetes_pod_disruption_budget_v1" "this" {
  for_each = local.with_pdb

  metadata {
    name      = each.key
    namespace = kubernetes_deployment_v1.this[each.key].metadata[0].namespace
    labels    = local.labels[each.key]
  }

  spec {
    max_unavailable = "1"
    selector {
      match_labels = { "app.kubernetes.io/name" = each.key }
    }
  }
}
