output "platform" {
  description = "07-eks-app 등이 쓰는 값 (06-eks-pod 계약 platform)"
  value = {
    storage_classes       = compact([try(kubernetes_storage_class_v1.gp3[0].metadata[0].name, ""), try(kubernetes_storage_class_v1.efs[0].metadata[0].name, "")])
    default_storage_class = try(var.storage.gp3.default, false) ? var.storage.gp3.name : null
    efs_storage_class     = try(kubernetes_storage_class_v1.efs[0].metadata[0].name, null)
    # L7 입구: Istio gateway가 있으면 istio IngressClass (사이트가 Istio를 고름), 아니면 alb
    ingress_class    = local.istio_gw_on ? kubernetes_ingress_class_v1.istio[0].metadata[0].name : var.lb_controller == null ? null : var.lb_controller.ingress_class
    lb_controller    = var.lb_controller == null ? null : { chart = try(helm_release.lbc[0].version, null), image_tag = var.lb_controller.image_tag }
    node_autoscaler  = var.cluster_autoscaler != null ? "cluster-autoscaler" : var.karpenter != null ? "karpenter" : null
    karpenter        = var.karpenter == null ? null : { node_pool = local.kp_name, node_role = module.kp_node_role[0].name, queue = module.kp_queue[0].name }
    priority_classes = keys(kubernetes_priority_class_v1.this)
    pod_security     = var.pod_security == null ? null : { enforce = var.pod_security.enforce, warn = var.pod_security.warn }
    keda             = local.keda_on ? { version = helm_release.keda[0].version, aws_scalers = sort(var.keda.aws_scalers), operator_role = try(local.role_arns["keda"], null) } : null
    kyverno          = local.kv_on ? { version = helm_release.kyverno[0].version, action = var.kyverno.action, policies = sort(var.kyverno.policies) } : null
    istio = local.istio_on ? {
      version      = var.istio.tag
      inject_label = var.istio.inject_apps ? { "istio-injection" = "enabled" } : {} # 07 namespace에 붙여 sidecar 주입
      strict_mtls  = var.istio.strict_mtls
      gateway      = local.istio_gw_on ? { service = helm_release.istio_gateway[0].name, namespace = helm_release.istio_gateway[0].namespace, scheme = var.istio.gateway.scheme, nlb = local.istio_nlb_name } : null
    } : null
  }
}

output "pod_role_arns" {
  description = "Pod Identity 역할 키 → ARN"
  value       = local.role_arns
}

output "settings" {
  description = "주요 설정 (확인·테스트용)"
  value = {
    lbc_chart             = var.lb_controller == null ? null : { repository = helm_release.lbc[0].repository, chart = helm_release.lbc[0].chart, version = helm_release.lbc[0].version }
    lbc_values            = var.lb_controller == null ? null : yamldecode(helm_release.lbc[0].values[0])
    ca_chart              = var.cluster_autoscaler == null ? null : { repository = helm_release.ca[0].repository, chart = helm_release.ca[0].chart, version = helm_release.ca[0].version }
    ca_values             = var.cluster_autoscaler == null ? null : yamldecode(helm_release.ca[0].values[0])
    kp_chart              = var.karpenter == null ? null : { repository = helm_release.karpenter[0].repository, chart = helm_release.karpenter[0].chart, version = helm_release.karpenter[0].version }
    kp_values             = local.kp_values
    kp_node_class         = local.kp_node_class
    kp_node_pool          = local.kp_node_pool
    kp_events             = { for k, m in module.kp_event_rule : k => jsondecode(m.rule.event_pattern) }
    gp3_parameters        = try(kubernetes_storage_class_v1.gp3[0].parameters, null)
    efs_parameters        = try(kubernetes_storage_class_v1.efs[0].parameters, null)
    istio_charts          = { for k, r in { base = helm_release.istio_base, cni = helm_release.istio_cni, istiod = helm_release.istiod, gateway = helm_release.istio_gateway } : k => { repository = r[0].repository, chart = r[0].chart, version = r[0].version, namespace = r[0].namespace } if length(r) > 0 }
    istio_values          = { for k, r in { base = helm_release.istio_base, cni = helm_release.istio_cni, istiod = helm_release.istiod, gateway = helm_release.istio_gateway, mesh = helm_release.istio_mesh } : k => yamldecode(r[0].values[0]) if length(r) > 0 }
    keda_policy           = try(jsondecode(module.pod_roles[0].inline_policies["keda"]), null)
    keda_values           = local.keda_on ? yamldecode(helm_release.keda[0].values[0]) : null
    kyverno_values        = local.kv_on ? yamldecode(helm_release.kyverno[0].values[0]) : null
    kyverno_policy_values = local.kv_policy_values
    kyverno_policy_chart  = local.kv_on && length(var.kyverno.policies) > 0
    istio_ingress_class   = try(kubernetes_ingress_class_v1.istio[0].spec[0].controller, null)
  }
}
