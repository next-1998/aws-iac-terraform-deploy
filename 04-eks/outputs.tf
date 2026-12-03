output "cluster" {
  description = "클러스터 정보 (/iac/<site>/04-eks/cluster와 같음)"
  value       = local.cluster_contract
}

output "eks_kms_key" {
  value = local.enabled ? { arn = module.eks_common[0].contract.kms_key_arn, source = module.eks_common[0].contract.kms_key_source } : null
}

output "addons_enabled" {
  description = "켜진 addon → 버전 (빈칸 = 클러스터 버전의 기본 버전)"
  value       = local.addon_versions

  precondition {
    condition     = length(local.addons_csv_errors) == 0
    error_message = "04-eks/src/addons.csv 오류: ${join(" / ", local.addons_csv_errors)}"
  }
  precondition {
    condition     = length(local.addons_missing_required) == 0
    error_message = "꼭 있어야 하는 addon이 꺼져 있습니다: ${join(", ", local.addons_missing_required)}. src/addons.csv에서 enabled = true로 하세요."
  }
  precondition {
    condition     = length(local.addons_missing_after) == 0
    error_message = "먼저 있어야 할 addon이 꺼져 있습니다 (addon ← 필요한 addon): ${join(", ", local.addons_missing_after)}."
  }
  precondition {
    condition     = length(local.addons_public_blocked) == 0
    error_message = "인터넷이 없는 VPC(01-network enable_public = false)에서는 설치할 수 없는 addon이 켜져 있습니다: ${join(", ", local.addons_public_blocked)}. 이미지를 ECR Public(public.ecr.aws)에서 받기 때문입니다. src/addons.csv에서 끄세요."
  }
  precondition {
    condition     = alltrue([for k in keys(var.eks_addon_configs) : contains(keys(local.addons_enabled), k)])
    error_message = "eks_addon_configs에 켜지 않은 addon이 있습니다: ${join(", ", [for k in keys(var.eks_addon_configs) : k if !contains(keys(local.addons_enabled), k)])}."
  }
}

# 노드그룹·서브넷·endpoint 검사
output "node_group_check" {
  value = local.enabled ? { for k, m in module.eks_nodegroup : k => m.capacity } : null

  precondition {
    condition     = !local.enabled || length(var.eks_node_groups) > 0
    error_message = "eks_cluster가 있으면 eks_node_groups가 하나 이상 있어야 합니다."
  }
  precondition {
    condition     = !local.enabled || length([for k, v in var.eks_node_groups : k if v.slot == "mgmt"]) > 0
    error_message = "slot = \"mgmt\"인 노드그룹이 하나 이상 있어야 합니다 (시스템 Pod와 컨트롤 플레인 ENI를 둠)."
  }
  precondition {
    condition     = !local.enabled || length(try(local.network.base.azs, [])) >= 2
    error_message = "EKS는 AZ가 2개 이상이어야 합니다 (01-network az_count)."
  }
  precondition {
    condition     = !local.enabled || length(try(module.eks_common[0].missing, {})) == 0
    error_message = "서브넷이 없는 노드그룹이 있습니다 (노드그룹: AZ): ${jsonencode(try(module.eks_common[0].missing, {}))}. 태그 Use-eks-<노드그룹> = true (Tier = private) 서브넷도 없고 VPC에 내부 대역(01-network vpc_cidrs의 100.64.0.0/16 internal)도 없습니다."
  }
  precondition {
    condition     = !local.enabled || alltrue([for k, m in module.eks_nodegroup : m.capacity.ok])
    error_message = "max_size가 서브넷 IP보다 많은 노드그룹이 있습니다: ${join(", ", [for k, m in module.eks_nodegroup : "${k} (max_size ${m.capacity.max_size} > 최대 ${m.capacity.max_nodes}대: 노드당 IP ${m.capacity.worst_ips}, 서브넷 IP ${m.capacity.subnet_ips})" if !m.capacity.ok])}. max_size를 줄이거나 인스턴스 유형·서브넷을 바꾸세요."
  }
}

locals {
  # 공인 인터넷이 없는 사이트(01-network enable_public = false)에서 EKS가 쓰는 VPC endpoint
  eks_required_endpoints = ["ec2", "ecr.api", "ecr.dkr", "sts", "logs", "monitoring", "eks", "eks-auth", "elasticloadbalancing"]
  eks_missing_endpoints = local.enabled && !try(local.network.base.enable_public, false) ? concat(
    [for e in local.eks_required_endpoints : e if !contains(try(local.network.endpoints.interface, []), e)],
    contains(keys(try(local.network.endpoints.gateway, {})), "s3") ? [] : ["s3 (gateway)"],
  ) : []
}

output "endpoint_check" {
  value = local.eks_missing_endpoints

  precondition {
    condition     = length(local.eks_missing_endpoints) == 0
    error_message = "인터넷이 없는 VPC에 EKS용 VPC endpoint가 없습니다: ${join(", ", local.eks_missing_endpoints)}. 01-network interface_endpoints(·gateway_endpoints)에 추가하고 01-network를 먼저 apply하세요."
  }
}

# 경고만: EKS 관리 서버(03-compute eksadm)가 없으면 클러스터 API(private)에 접속할 곳이 없음
check "eksadm" {
  assert {
    condition     = !local.enabled || local.eksadm != null
    error_message = "03-compute에 EKS 관리 서버(eksadm)가 없습니다. API 443 허용·kubeconfig를 만들지 않습니다. 03-compute eksadm.enabled = true로 배포한 뒤 04-eks를 다시 apply하세요."
  }
}

# 설정 요약 (검토·테스트용: plan에서 바로 보이는 값만)
output "settings" {
  value = local.enabled ? {
    cluster_name    = module.eks_common[0].contract.cluster_name
    ng_subnet_cidrs = module.eks_common[0].contract.ng_subnet_cidrs
    ng_tagged       = module.eks_common[0].contract.ng_tagged
    mgmt_node_group = module.eks_common[0].mgmt_node_group
    log_groups      = sort([for k, v in module.eks_common[0].contract.log_groups : v.name])
    pod_roles       = sort(keys(local.pod_roles))
    addons_base     = sort([for n, a in local.addon_inputs : n if local.addon_catalog[n].phase == "base"])
    addons_node     = sort([for n, a in local.addon_inputs : n if local.addon_catalog[n].phase == "node"])
    admins          = length(local.cluster_admins)
    backup_tags     = local.backup_tags
    configs         = { for n, c in local.addon_configs : n => c if c != null }
    node_roles      = local.node_roles
    node_labels     = { for k, m in module.eks_nodegroup : k => m.node_group.labels }
    node_taints     = { for k, m in module.eks_nodegroup : k => m.node_group.taints }
    placement       = local.placement
  } : null
}
