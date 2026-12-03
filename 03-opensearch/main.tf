############################################################
# 03-opensearch
#   OpenSearch Serverless 컬렉션 하나 (로그 검색용, 선택 기능. state 하나)
#   - opensearch-core : VPC endpoint(01-network VPC endpoint 서브넷·공용 SG), 암호화·네트워크·보관 정책, 컬렉션, 관리자 data access 정책
#   읽는 값: /iac/<site>/01-network/* 만 (03-compute·03-database·03-cache와 서로 읽지 않음 → 병렬 가능)
#   결과는 /iac/<site>/03-opensearch/opensearch (05-eks-node fluent-bit가 읽어 직접 전송)
#   로그를 넣는 쪽 권한(data access 정책)은 넣는 단계가 만듦 (뒤 번호 단계의 역할을 여기서 알 수 없음)
############################################################

locals {
  network_bundles = ["base", "subnets", "endpoints"]
  enabled         = var.opensearch != null
}

data "aws_caller_identity" "current" {}

# Terraform 실행 역할 (assumed-role 세션 → 역할 ARN). 관리자로 등록
data "aws_iam_session_context" "current" {
  arn = data.aws_caller_identity.current.arn
}

# 민감 정보가 아닌 String 파라미터라 insecure_value로 읽습니다.
data "aws_ssm_parameter" "network" {
  for_each = local.enabled ? toset(local.network_bundles) : toset([])
  name     = "/iac/${var.site}/01-network/${each.key}"
}

locals {
  network = { for k, p in data.aws_ssm_parameter.network : k => jsondecode(p.insecure_value) }

  admin_principal_arns = local.enabled ? distinct(compact(concat(
    [data.aws_iam_session_context.current.issuer_arn],
    var.opensearch.admin_role_arns,
  ))) : []

  # 이름 32자 한도 (AWS): 가장 긴 이름 = <접두어>-vpce-aoss-01 또는 <접두어>-os-<키>-enc|net|ret|adm
  #   넘으면 리소스를 만들지 않고 output opensearch_name_check가 이유를 보여 주며 막음
  name_prefix  = try(local.network.base.name_prefix, "")
  name_max_len = local.enabled ? length(local.name_prefix) + max(13, 8 + length(var.opensearch.key)) : 0
  names_ok     = local.name_max_len <= 32

  # VPC endpoint 자리: 01-network VPC endpoint 서브넷(AZ마다) + 공용 SG (interface endpoint가 있을 때 만들어짐)
  #   없으면 리소스를 만들지 않고 output opensearch_vpce_check가 이유를 보여 주며 막음
  vpce_ok = !local.enabled || (
    try(local.network.endpoints.vpce_sg_id, null) != null &&
    alltrue([for az in try(local.network.base.azs, []) : try(local.network.subnets.ids.vpce[az], null) != null])
  )

  # vpce 서브넷 자리: OpenSearch endpoint가 AZ마다 IP 1개를 씀. interface endpoint로 꽉 차면 apply에서 실패하므로 plan에서 막음
  #   01-network vpce_reserved_ips = 1이면 01-network 용량 검사가 이미 보장. 예전 01-network 계약(용량 값 없음)은 검사 생략
  vpce_capacity = try(local.network.endpoints.vpce_capacity, null)
  vpce_used     = length(try(local.network.endpoints.interface, []))
  vpce_room_ok  = !local.enabled || local.vpce_capacity == null || local.vpce_capacity - local.vpce_used >= 1
}

module "opensearch" {
  source = "../deployment/opensearch-core"
  count  = local.enabled && local.names_ok && local.vpce_ok && local.vpce_room_ok ? 1 : 0

  network              = local.network
  key                  = var.opensearch.key
  retention_days       = var.opensearch.retention_days
  standby_replicas     = coalesce(var.opensearch.standby_replicas, var.operation_mode == "enable")
  admin_principal_arns = local.admin_principal_arns

  central_kms_key_arns   = var.central_kms_key_arns
  kms_key_administrators = var.kms_key_administrators
  protect_kms_keys       = local.protect.kms_keys
  common_tags            = var.common_tags
}

module "contract" {
  source = "../../aws-iac-terraform-module/module/management/aws-ssm-parameter-workload"
  count  = length(module.opensearch)

  path_prefix = "/iac/${var.site}/03-opensearch"
  description = "03-opensearch 묶음 (컬렉션 주소, ARN, VPC endpoint)"
  parameters = {
    opensearch = module.opensearch[0].contract
  }

  common_tags = var.common_tags
  site        = var.site
  stack       = "03-opensearch"
  key_target  = "contract"
}
