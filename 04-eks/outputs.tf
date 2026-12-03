output "cluster" {
  description = "클러스터 정보 (/iac/<site>/04-eks/cluster와 같음)"
  value       = local.cluster_contract
}

output "eks_kms_key" {
  value = local.enabled ? { arn = module.eks_common[0].contract.kms_key_arn, source = module.eks_common[0].contract.kms_key_source } : null
}

# 클러스터 CSV 검사 (src/cluster.csv)
output "cluster_csv_check" {
  value = local.cluster_from_csv

  precondition {
    condition     = length(local.cluster_csv_errors) == 0
    error_message = "04-eks/src/cluster.csv 오류: ${join(" / ", local.cluster_csv_errors)}"
  }
}

# 컨트롤 플레인 서브넷·AZ 검사
output "control_plane_check" {
  value = local.enabled ? module.eks_common[0].contract.control_plane_subnets : null

  precondition {
    condition     = !local.enabled || length(try(local.network.base.azs, [])) >= 2
    error_message = "EKS는 AZ가 2개 이상이어야 합니다 (01-network az_count)."
  }
  precondition {
    condition     = !local.enabled || length(try(module.eks_common[0].cp_missing_azs, [])) == 0
    error_message = "컨트롤 플레인 서브넷이 없는 AZ가 있습니다: ${join(", ", try(module.eks_common[0].cp_missing_azs, []))}. 태그 Use-eks-${try(local.eks_cluster.control_plane_node_group, "mgmt")} = true (Tier = private) 서브넷도 없고 VPC에 내부 대역(01-network vpc_cidrs의 100.64.0.0/16 internal)도 없습니다."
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
    error_message = "03-compute에 EKS 관리 서버(eksadm)가 없습니다. API 443 허용을 만들지 않습니다. 03-compute eksadm.enabled = true로 배포한 뒤 04-eks를 다시 apply하세요."
  }
}

# 설정 요약 (검토·테스트용: plan에서 바로 보이는 값만)
output "settings" {
  value = local.enabled ? {
    cluster_name      = module.eks_common[0].contract.cluster_name
    from_csv          = local.cluster_from_csv
    slot_subnet_cidrs = module.eks_common[0].contract.slot_subnet_cidrs
    cp_tagged         = module.eks_common[0].contract.control_plane_tagged
    base_addons       = sort(keys(local.base_addon_inputs))
    pod_roles         = sort(keys(module.eks_pod_roles[0].role_arns))
    admins            = length(local.cluster_admins)
    backup_tags       = local.backup_tags
    log_groups        = sort([for k, v in module.eks_common[0].contract.log_groups : v.name])
  } : null
}
