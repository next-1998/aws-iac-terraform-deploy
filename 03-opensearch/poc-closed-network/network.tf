############################################################
# 폐쇄 VPC: 인터넷 게이트웨이·NAT 없음. AWS 서비스는 VPC endpoint로만
#   interface endpoint
#     logs        : 테스트 EC2가 CloudWatch Logs에 로그를 넣음 (D 방식 출발점)
#     firehose    : 테스트 EC2가 Firehose에 직접 넣음 (비용 옵션: fluent-bit → Firehose)
#     ssm, ssmmessages, ec2messages : Session Manager로 테스트 EC2 접속
#     aoss        : 확인 대상 (aoss.tf)
############################################################
data "aws_availability_zones" "available" {
  state = "available"
}

locals {
  azs = slice(data.aws_availability_zones.available.names, 0, 2)

  interface_endpoints = {
    logs        = "logs"
    firehose    = "kinesis-firehose"
    ssm         = "ssm"
    ssmmessages = "ssmmessages"
    ec2messages = "ec2messages"
  }
}

resource "aws_vpc" "this" {
  cidr_block           = var.vpc_cidr
  enable_dns_support   = true
  enable_dns_hostnames = true

  tags = { Name = "${var.name}-vpc" }
}

resource "aws_subnet" "private" {
  for_each = { for i, az in local.azs : az => i }

  vpc_id            = aws_vpc.this.id
  availability_zone = each.key
  cidr_block        = cidrsubnet(var.vpc_cidr, 2, each.value)

  tags = { Name = "${var.name}-sbn-${each.key}" }
}

# 기본 라우트 테이블에는 local 경로만 있음 (인터넷 경로 없음)

resource "aws_security_group" "endpoint" {
  name        = "${var.name}-sg-vpce"
  description = "VPC endpoints: HTTPS from VPC"
  vpc_id      = aws_vpc.this.id

  ingress {
    description = "HTTPS from VPC"
    from_port   = 443
    to_port     = 443
    protocol    = "tcp"
    cidr_blocks = [var.vpc_cidr]
  }
}

resource "aws_security_group" "client" {
  name        = "${var.name}-sg-client"
  description = "PoC test client: HTTPS to VPC only"
  vpc_id      = aws_vpc.this.id

  egress {
    description = "HTTPS to VPC endpoints"
    from_port   = 443
    to_port     = 443
    protocol    = "tcp"
    cidr_blocks = [var.vpc_cidr]
  }
}

resource "aws_security_group" "firehose" {
  name        = "${var.name}-sg-firehose"
  description = "Firehose ENI: HTTPS to VPC only"
  vpc_id      = aws_vpc.this.id

  egress {
    description = "HTTPS to OpenSearch Serverless endpoint"
    from_port   = 443
    to_port     = 443
    protocol    = "tcp"
    cidr_blocks = [var.vpc_cidr]
  }
}

resource "aws_vpc_endpoint" "interface" {
  for_each = local.interface_endpoints

  vpc_id              = aws_vpc.this.id
  service_name        = "com.amazonaws.${var.region}.${each.value}"
  vpc_endpoint_type   = "Interface"
  subnet_ids          = [for s in aws_subnet.private : s.id]
  security_group_ids  = [aws_security_group.endpoint.id]
  private_dns_enabled = true

  tags = { Name = "${var.name}-vpce-${each.key}" }
}
