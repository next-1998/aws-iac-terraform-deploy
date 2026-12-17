############################################################
# DNS 전달 값 (DevOps 계정 GitLab Runner → 이 클러스터 비공개 API 주소 조회용, 2026-12-17)
#   EKS 비공개 API 주소는 EKS가 클러스터 VPC에만 연결한 비공개 존에 있음 → DevOps VPC의 Resolver 전달 규칙이
#   이 VPC의 Resolver inbound로 질의를 보내야 함. 규칙은 cicd repo 01-network(DevOps 영역)가 만들고, 값은 여기서 남김
#     /iac/<site>/04-eks/dns-forward = { domain = 클러스터 endpoint 이름(소문자), target_ips = Resolver inbound IP, cluster = 이름 }
#   만드는 조건: 00-bootstrap deploy_mode가 with_cicd·service + 01-network resolver_inbound가 켜짐(inbound IP 있음)
#   service(계정 분리): 이 파라미터만 RAM으로 DevOps 계정(00-bootstrap cicd_runner.account_id)에 공유
#     → 공유는 advanced 등급만 가능 (파라미터 1개, 유료) / 값은 String (비밀 아님, KMS 공유 불필요)
#     → 조직 공유가 꺼진 조직·조직 밖이면 DevOps 계정이 RAM 초대 수락 (CHECKLIST.md)
#   with_cicd(같은 계정): 공유 없이 cicd 01-network가 경로로 바로 읽음
#   클러스터를 새로 만들면 endpoint 이름이 바뀜 → cicd 01-network를 다시 apply (값은 자동으로 새로 읽음)
############################################################
data "aws_ssm_parameter" "bootstrap_deploy" {
  count = local.enabled ? 1 : 0
  name  = "/iac/_account/00-bootstrap/deploy" # 없으면 ParameterNotFound → 00-bootstrap을 다시 apply (2026-12-17에 추가된 값)
}

locals {
  bootstrap_deploy = try(jsondecode(data.aws_ssm_parameter.bootstrap_deploy[0].insecure_value), { mode = "standalone", runner_account_id = null })
  rslv_in_ips      = try(local.network.dns.resolver_inbound_ips, [])
  dns_fwd_on       = local.cluster_ready && local.bootstrap_deploy.mode != "standalone" && length(local.rslv_in_ips) > 0
  dns_fwd_share_on = local.dns_fwd_on && local.bootstrap_deploy.mode == "service" && try(local.bootstrap_deploy.runner_account_id, null) != null
  dns_fwd_value = local.dns_fwd_on ? {
    domain     = lower(trimsuffix(trimprefix(module.eks_cluster[0].cluster.endpoint, "https://"), "/"))
    target_ips = local.rslv_in_ips
    cluster    = module.eks_cluster[0].cluster.name
  } : null
}

module "dns_forward" {
  source = "../../aws-iac-terraform-module/module/management/aws-ssm-parameter-workload"
  count  = local.dns_fwd_on ? 1 : 0

  path_prefix = "/iac/${var.site}/04-eks"
  description = "04-eks DNS 전달 값 (cicd 01-network가 읽어 Resolver 전달 규칙을 만듦)"
  tier        = "Advanced" # RAM 공유는 advanced 등급만
  parameters = {
    "dns-forward" = local.dns_fwd_value
  }

  common_tags = var.common_tags
  site        = var.site
  stack       = "04-eks"
  key_target  = "dnsfwd"
}

module "dns_forward_share" {
  source = "../../aws-iac-terraform-module/module/management/aws-ram-workload/resource-share"
  count  = local.dns_fwd_share_on ? 1 : 0

  name                      = "${local.network.base.name_prefix}-ram-dnsfwd-01"
  allow_external_principals = true # 계정 ID로 공유 (조직 공유가 켜진 같은 조직이면 초대 없이 바로)

  common_tags = var.common_tags
  site        = var.site
  stack       = "04-eks"
  key_target  = "dnsfwd"
}

module "dns_forward_share_resource" {
  source = "../../aws-iac-terraform-module/module/management/aws-ram-workload/resource-association"
  count  = local.dns_fwd_share_on ? 1 : 0

  resource_share_arn = module.dns_forward_share[0].arn
  resources          = { param = module.dns_forward[0].arns["dns-forward"] }
}

module "dns_forward_share_principal" {
  source = "../../aws-iac-terraform-module/module/management/aws-ram-workload/principal-association"
  count  = local.dns_fwd_share_on ? 1 : 0

  resource_share_arn = module.dns_forward_share[0].arn
  principals         = [local.bootstrap_deploy.runner_account_id]
}

output "dns_forward" {
  description = "DNS 전달 값 (cicd 01-network가 읽음). 꺼져 있으면 이유"
  value = local.dns_fwd_on ? {
    parameter = "/iac/${var.site}/04-eks/dns-forward"
    shared_to = local.dns_fwd_share_on ? local.bootstrap_deploy.runner_account_id : null
    reason    = null
    } : {
    parameter = null
    shared_to = null
    reason = !local.cluster_ready ? "클러스터 없음" : (
      local.bootstrap_deploy.mode == "standalone" ? "deploy_mode = standalone (CI/CD 없음)" : "01-network resolver_inbound 꺼짐 (DevOps VPC에서 이 VPC 이름을 조회할 inbound 없음)"
    )
  }
}
