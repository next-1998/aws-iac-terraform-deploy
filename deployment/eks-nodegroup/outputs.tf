output "node_group" {
  value = {
    name            = module.node_group.name
    ami             = local.custom_ami ? var.config.ami_id : local.ami_type
    release_version = module.node_group.release_version
    role_arn        = module.role.arn
    sg_id           = module.sg.securitygroup_id
    launch_template = module.launch_template.id
    slot            = var.config.slot
    labels          = local.labels # 사이트 labels + iac/role
    taints          = local.taints # 사이트 taints + 코드 taint
  }
}

output "ready_cluster_name" {
  description = "노드그룹을 만든 뒤의 클러스터 이름 (노드가 필요한 addon이 이 값을 받음)"
  value       = module.node_group.cluster_name
}

output "capacity" {
  description = "노드 수 검사 (04-eks가 plan에서 막음)"
  value = {
    max_size     = var.config.max_size
    max_nodes    = local.max_nodes
    worst_ips    = local.worst_ips
    subnet_ips   = local.subnet_ips
    ips_per_node = local.ips_per_node
    ok           = var.config.max_size <= local.max_nodes
  }
}
