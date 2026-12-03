############################################################
# OpenSearch Serverless 컬렉션 (로그용 time series)
#   모든 설정이 AWS API (REST API·Lambda 없음)
#   1) VPC endpoint  : 01-network VPC endpoint 서브넷 + 공용 SG (VPC 대역 → 443). 다른 interface endpoint와 같은 방식
#   2) 암호화 정책   : opensearch 키 (컬렉션보다 먼저)
#   3) 네트워크 정책 : 공개 차단, 이 VPC endpoint만 (컬렉션 + Dashboards)
#   4) 컬렉션        : time series, 대기 복제본은 운영 모드에서만
#   5) lifecycle     : 인덱스 보관 기간
#   6) data access   : 관리자 (로그를 넣는 쪽 권한은 넣는 단계가 자기 정책으로. 예: 05-eks-node fluent-bit)
############################################################
module "vpc_endpoint" {
  source = "../../../aws-iac-terraform-module/module/analytics/aws-opensearchserverless-workload/vpc-endpoint"

  name               = local.names.vpce
  vpc_id             = local.base.vpc_id
  subnet_ids         = local.vpce_subnet_ids
  security_group_ids = compact([local.vpce_sg_id])
}

module "encryption_policy" {
  source = "../../../aws-iac-terraform-module/module/analytics/aws-opensearchserverless-workload/security-policy"

  name        = local.names.encryption
  type        = "encryption"
  description = "${local.collection_name} encryption (opensearch key)"
  policy = jsonencode({
    Rules       = [{ ResourceType = "collection", Resource = ["collection/${local.collection_name}"] }]
    AWSOwnedKey = false
    KmsARN      = local.os_kms_key_arn
  })
}

module "network_policy" {
  source = "../../../aws-iac-terraform-module/module/analytics/aws-opensearchserverless-workload/security-policy"

  name        = local.names.network
  type        = "network"
  description = "${local.collection_name} private access via VPC endpoint only"
  policy = jsonencode([{
    Rules = [
      { ResourceType = "collection", Resource = ["collection/${local.collection_name}"] },
      { ResourceType = "dashboard", Resource = ["collection/${local.collection_name}"] },
    ]
    AllowFromPublic = false
    SourceVPCEs     = [module.vpc_endpoint.id]
  }])
}

module "collection" {
  source = "../../../aws-iac-terraform-module/module/analytics/aws-opensearchserverless-workload/collection"

  name             = local.collection_name
  description      = "${local.site} logs"
  type             = "TIMESERIES"
  standby_replicas = var.standby_replicas

  common_tags   = var.common_tags
  resource_tags = local.resource_tags
  site          = local.site
  stack         = var.name
  key_target    = replace(var.key, "-", "_")

  depends_on = [module.encryption_policy, module.network_policy]
}

module "retention_policy" {
  source = "../../../aws-iac-terraform-module/module/analytics/aws-opensearchserverless-workload/lifecycle-policy"

  name        = local.names.retention
  description = "${local.collection_name} index retention ${var.retention_days}d"
  policy = jsonencode({
    Rules = [{ ResourceType = "index", Resource = ["index/${local.collection_name}/*"], MinIndexRetention = "${var.retention_days}d" }]
  })
}

module "admin_access_policy" {
  source = "../../../aws-iac-terraform-module/module/analytics/aws-opensearchserverless-workload/access-policy"

  name        = local.names.admin
  description = "${local.collection_name} administrators"
  policy = jsonencode([{
    Rules = [
      { ResourceType = "collection", Resource = ["collection/${local.collection_name}"], Permission = ["aoss:*"] },
      { ResourceType = "index", Resource = ["index/${local.collection_name}/*"], Permission = ["aoss:*"] },
    ]
    Principal = var.admin_principal_arns
  }])
}
