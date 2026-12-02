############################################################
# OpenSearch Serverless: 모두 AWS API (REST API·Lambda 없음)
#   VPC endpoint (classic / nextgen) → 네트워크 정책(공개 차단, SourceVPCEs만)
#   암호화 정책 → 컬렉션(time series, 대기 복제본 끔 = 최소 비용)
#   data access policy (Firehose 역할, 테스트 EC2 역할, 관리자)
#   lifecycle policy (보관 1일: 생성 가능 여부만 확인)
############################################################
data "aws_caller_identity" "current" {}

locals {
  collection_name = "${var.name}-logs"
  index_direct    = "poc-direct" # 비용 옵션: 클라이언트 → Firehose → OpenSearch
  index_cwlogs    = "poc-cwlogs" # D 방식: CloudWatch Logs 구독 → Firehose → OpenSearch
}

# ── VPC endpoint (확인 대상) ─────────────────────────────────────
resource "aws_opensearchserverless_vpc_endpoint" "classic" {
  count = var.aoss_endpoint_type == "classic" ? 1 : 0

  name               = "${var.name}-vpce-aoss"
  vpc_id             = aws_vpc.this.id
  subnet_ids         = [for s in aws_subnet.private : s.id]
  security_group_ids = [aws_security_group.endpoint.id]
}

resource "aws_vpc_endpoint" "aoss_nextgen" {
  count = var.aoss_endpoint_type == "nextgen" ? 1 : 0

  vpc_id              = aws_vpc.this.id
  service_name        = "com.amazonaws.${var.region}.aoss-data"
  vpc_endpoint_type   = "Interface"
  subnet_ids          = [for s in aws_subnet.private : s.id]
  security_group_ids  = [aws_security_group.endpoint.id]
  private_dns_enabled = true

  tags = { Name = "${var.name}-vpce-aoss" }
}

locals {
  aoss_vpce_id = var.aoss_endpoint_type == "classic" ? aws_opensearchserverless_vpc_endpoint.classic[0].id : aws_vpc_endpoint.aoss_nextgen[0].id
}

# ── 정책 ─────────────────────────────────────────────────────────
resource "aws_opensearchserverless_security_policy" "encryption" {
  name = "${var.name}-enc"
  type = "encryption"
  policy = jsonencode({
    Rules       = [{ ResourceType = "collection", Resource = ["collection/${local.collection_name}"] }]
    AWSOwnedKey = true # PoC는 AWS 소유 키. 실제 구현은 CMK
  })
}

resource "aws_opensearchserverless_security_policy" "network" {
  name = "${var.name}-net"
  type = "network"
  policy = jsonencode([{
    Rules = [
      { ResourceType = "collection", Resource = ["collection/${local.collection_name}"] },
      { ResourceType = "dashboard", Resource = ["collection/${local.collection_name}"] },
    ]
    AllowFromPublic = false
    SourceVPCEs     = [local.aoss_vpce_id]
  }])
}

resource "aws_opensearchserverless_access_policy" "data" {
  name = "${var.name}-data"
  type = "data"
  policy = jsonencode([{
    Rules = [
      {
        ResourceType = "collection"
        Resource     = ["collection/${local.collection_name}"]
        Permission   = ["aoss:CreateCollectionItems", "aoss:DescribeCollectionItems", "aoss:UpdateCollectionItems"]
      },
      {
        ResourceType = "index"
        Resource     = ["index/${local.collection_name}/*"]
        Permission   = ["aoss:CreateIndex", "aoss:DescribeIndex", "aoss:UpdateIndex", "aoss:ReadDocument", "aoss:WriteDocument"]
      },
    ]
    Principal = concat([aws_iam_role.firehose.arn, aws_iam_role.client.arn], var.admin_principal_arns)
  }])
}

resource "aws_opensearchserverless_lifecycle_policy" "retention" {
  name = "${var.name}-ret"
  type = "retention"
  policy = jsonencode({
    Rules = [{ ResourceType = "index", Resource = ["index/${local.collection_name}/*"], MinIndexRetention = "1d" }]
  })
}

# ── 컬렉션 ───────────────────────────────────────────────────────
resource "aws_opensearchserverless_collection" "this" {
  name             = local.collection_name
  type             = "TIMESERIES"
  standby_replicas = "DISABLED" # 최소 비용 (개발·테스트)

  depends_on = [
    aws_opensearchserverless_security_policy.encryption,
    aws_opensearchserverless_security_policy.network,
  ]
}
