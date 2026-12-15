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

# EKS 관리 서버 (eksadm)
output "eksadm" {
  description = "EKS 관리 서버 (서버 ID, IP, 서브넷 태그 종류, 설치 도구). 끄면 null"
  value = local.eksadm_on ? {
    instance_id = module.ec2_eksadm[0].instance_id
    private_ip  = module.ec2_eksadm[0].private_ip
    subnet_use  = module.eksadm_common[0].contract.subnet_use
    tools       = module.ec2_eksadm[0].tools.versions
  } : null

  precondition {
    condition     = !local.eksadm_wanted || var.eksadm.ami != null
    error_message = "eksadm.ami가 없습니다. EKS 관리 서버 AMI ID를 넣거나 eksadm.enabled = false로 끄세요."
  }
  precondition {
    condition     = !local.eksadm_wanted || var.eksadm.project_access != null
    error_message = "eksadm.project_access를 정하지 않았습니다. 프로젝트 수행자(project_adm, project_dev)가 EKS 관리 서버에 SSH로 접근하는지 협의해 true 또는 false로 넣으세요."
  }
  precondition {
    condition     = !local.eksadm_wanted || !local.eksadm_grow || (local.ebs_grow.enabled && try(local.ebs_grow.lambda_arn, null) != null)
    error_message = "eksadm 볼륨에 auto_grow가 있는데 02-shared EBS 자동 증설 Lambda가 꺼져 있습니다. 02-shared ebs_auto_grow.enabled = true로 apply한 뒤 다시 plan하세요."
  }
  precondition {
    condition     = length(local.eksadm_errors) == 0
    error_message = "EKS 관리 서버: ${join(" / ", local.eksadm_errors)}"
  }
  precondition {
    condition     = !local.eksadm_on || length(setsubtract(var.eksadm.backup_plans, keys(local.backup_tag_keys))) == 0
    error_message = "eksadm.backup_plans에 02-shared에 없는 백업 플랜이 있습니다: ${join(", ", setsubtract(var.eksadm.backup_plans, keys(local.backup_tag_keys)))}."
  }
}

# 경고만: EKS 관리 서버를 끄면 클러스터 API(private)에 접속할 곳은 사이트가 따로 마련해야 함
# 경고만: 컨트롤 플레인 전용 서브넷(Use-ekscp)의 빈 IP가 6개 미만이면 EKS 버전 업그레이드가 실패할 수 있음 (AWS: 최소 6개, 권장 16개)
check "cp_free_ips" {
  assert {
    condition     = !local.enabled || alltrue([for id, n in module.eks_common[0].cp_free_ips : n >= 6])
    error_message = "EKS 컨트롤 플레인 서브넷(Use-ekscp)의 빈 IP가 6개보다 적습니다: ${local.enabled ? join(", ", [for id, n in module.eks_common[0].cp_free_ips : "${id}(${n}개)" if n < 6]) : ""}. EKS 버전 업그레이드가 실패할 수 있습니다 (AWS: 최소 6개, 권장 16개)."
  }
}

check "eksadm" {
  assert {
    condition     = !local.enabled || var.eksadm.enabled
    error_message = "EKS 관리 서버(eksadm)를 껐습니다. 클러스터 API(private)에 접속할 곳(04-eks sg_rules.csv 허용, admin_role_arns 등록)을 사이트가 따로 마련해야 합니다."
  }
}

# 설정 요약 (검토·테스트용: plan에서 바로 보이는 값만)
output "settings" {
  value = local.enabled ? {
    cluster_name      = module.eks_common[0].contract.cluster_name
    from_csv          = local.cluster_from_csv
    slot_subnet_cidrs = module.eks_common[0].contract.slot_subnet_cidrs
    cp_tagged         = module.eks_common[0].contract.control_plane_tagged
    cp_source         = module.eks_common[0].contract.control_plane_source
    base_addons       = sort(keys(local.base_addon_inputs))
    pod_roles         = sort(keys(module.eks_pod_roles[0].role_arns))
    admins            = length(local.cluster_admins)
    backup_tags       = local.backup_tags
    log_groups        = sort([for k, v in module.eks_common[0].contract.log_groups : v.name])
  } : null
}

# 경고만: eksadm 주말 중지를 켰는데 02-shared 주말 중지 Lambda가 꺼져 있으면 태그만 붙고 중지되지 않음
check "eksadm_weekend_stop" {
  assert {
    condition     = !local.eksadm_on || !var.eksadm.weekend_stop_enable || local.weekend_stop_on
    error_message = "eksadm.weekend_stop_enable = true이지만 02-shared ec2_weekend_stop.enabled = false입니다. 태그만 붙고 중지되지 않습니다."
  }
}
