output "addons" {
  value = merge(
    { for k, m in module.addon : k => m.version },
    { for k, m in module.addon_after : k => m.version },
  )
}

output "network_flow_monitor" {
  value = var.network_flow_monitor ? module.nfm_monitor[0].arn : null
}

output "kubeconfig" {
  value = local.kubeconfig_on ? "/etc/iac/kube/config" : null
}
