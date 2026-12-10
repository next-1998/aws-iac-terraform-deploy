output "platform" {
  description = "07-eks-app 등이 쓰는 값 (06-eks-pod 계약 platform)"
  value = {
    storage_classes       = compact([try(kubernetes_storage_class_v1.gp3[0].metadata[0].name, ""), try(kubernetes_storage_class_v1.efs[0].metadata[0].name, "")])
    default_storage_class = try(var.storage.gp3.default, false) ? var.storage.gp3.name : null
    efs_storage_class     = try(kubernetes_storage_class_v1.efs[0].metadata[0].name, null)
    ingress_class         = var.lb_controller == null ? null : var.lb_controller.ingress_class
    lb_controller         = var.lb_controller == null ? null : { chart = try(helm_release.lbc[0].version, null), image_tag = var.lb_controller.image_tag }
    node_autoscaler       = var.cluster_autoscaler == null ? null : "cluster-autoscaler"
    priority_classes      = keys(kubernetes_priority_class_v1.this)
    pod_security          = var.pod_security == null ? null : { enforce = var.pod_security.enforce, warn = var.pod_security.warn }
  }
}

output "pod_role_arns" {
  description = "Pod Identity 역할 키 → ARN"
  value       = local.role_arns
}

output "settings" {
  description = "주요 설정 (확인·테스트용)"
  value = {
    lbc_chart      = var.lb_controller == null ? null : { repository = helm_release.lbc[0].repository, chart = helm_release.lbc[0].chart, version = helm_release.lbc[0].version }
    lbc_values     = var.lb_controller == null ? null : yamldecode(helm_release.lbc[0].values[0])
    ca_chart       = var.cluster_autoscaler == null ? null : { repository = helm_release.ca[0].repository, chart = helm_release.ca[0].chart, version = helm_release.ca[0].version }
    ca_values      = var.cluster_autoscaler == null ? null : yamldecode(helm_release.ca[0].values[0])
    gp3_parameters = try(kubernetes_storage_class_v1.gp3[0].parameters, null)
    efs_parameters = try(kubernetes_storage_class_v1.efs[0].parameters, null)
  }
}
