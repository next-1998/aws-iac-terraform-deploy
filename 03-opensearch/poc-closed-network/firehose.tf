############################################################
# Firehose 2개 (둘 다 VPC 설정으로 폐쇄 VPC 안의 컬렉션에 전송, Lambda 없음)
#   direct : 클라이언트가 직접 넣음 (비용 옵션). 전체 문서를 S3에도 저장 (AllDocuments)
#   cwlogs : CloudWatch Logs 구독 필터가 넣음 (D 방식). Decompression + CloudWatchLogProcessing
############################################################
resource "aws_s3_bucket" "backup" {
  bucket_prefix = "${var.name}-fh-backup-"
  force_destroy = true # PoC: destroy 때 객체째 삭제
}

resource "aws_s3_bucket_public_access_block" "backup" {
  bucket                  = aws_s3_bucket.backup.id
  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

# ── Firehose 역할 ────────────────────────────────────────────────
resource "aws_iam_role" "firehose" {
  name = "${var.name}-role-firehose"
  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Principal = { Service = "firehose.amazonaws.com" }
      Action    = "sts:AssumeRole"
      Condition = { StringEquals = { "sts:ExternalId" = data.aws_caller_identity.current.account_id } }
    }]
  })
}

resource "aws_iam_role_policy" "firehose" {
  name = "firehose-delivery"
  role = aws_iam_role.firehose.id
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Sid      = "Aoss"
        Effect   = "Allow"
        Action   = ["aoss:APIAccessAll"]
        Resource = aws_opensearchserverless_collection.this.arn
      },
      {
        Sid    = "VpcEni"
        Effect = "Allow"
        Action = [
          "ec2:DescribeVpcs", "ec2:DescribeVpcAttribute", "ec2:DescribeSubnets", "ec2:DescribeSecurityGroups",
          "ec2:DescribeNetworkInterfaces", "ec2:CreateNetworkInterface", "ec2:CreateNetworkInterfacePermission",
          "ec2:DeleteNetworkInterface",
        ]
        Resource = "*"
      },
      {
        Sid      = "S3Backup"
        Effect   = "Allow"
        Action   = ["s3:AbortMultipartUpload", "s3:GetBucketLocation", "s3:GetObject", "s3:ListBucket", "s3:ListBucketMultipartUploads", "s3:PutObject"]
        Resource = [aws_s3_bucket.backup.arn, "${aws_s3_bucket.backup.arn}/*"]
      },
    ]
  })
}

# ── 스트림 ───────────────────────────────────────────────────────
locals {
  streams = merge(
    { direct = { index = local.index_direct, backup = "AllDocuments", cwlogs = false } },
    var.test_cwlogs ? { cwlogs = { index = local.index_cwlogs, backup = "FailedDocumentsOnly", cwlogs = true } } : {},
  )
}

resource "aws_kinesis_firehose_delivery_stream" "this" {
  for_each = local.streams

  name        = "${var.name}-${each.key}"
  destination = "opensearchserverless"

  opensearchserverless_configuration {
    collection_endpoint = aws_opensearchserverless_collection.this.collection_endpoint
    index_name          = each.value.index
    role_arn            = aws_iam_role.firehose.arn
    buffering_interval  = 60
    buffering_size      = 1
    s3_backup_mode      = each.value.backup

    s3_configuration {
      role_arn            = aws_iam_role.firehose.arn
      bucket_arn          = aws_s3_bucket.backup.arn
      prefix              = "${each.key}/"
      error_output_prefix = "${each.key}-errors/!{firehose:error-output-type}/"
      compression_format  = "GZIP"
    }

    vpc_config {
      subnet_ids         = [for s in aws_subnet.private : s.id]
      security_group_ids = [aws_security_group.firehose.id]
      role_arn           = aws_iam_role.firehose.arn
    }

    dynamic "processing_configuration" {
      for_each = each.value.cwlogs ? [true] : []
      content {
        enabled = true
        processors {
          type = "Decompression"
          parameters {
            parameter_name  = "CompressionFormat"
            parameter_value = "GZIP"
          }
        }
        processors {
          type = "CloudWatchLogProcessing"
          parameters {
            parameter_name  = "DataMessageExtraction"
            parameter_value = "true"
          }
        }
      }
    }
  }

  depends_on = [
    aws_iam_role_policy.firehose,
    aws_opensearchserverless_access_policy.data,
    aws_opensearchserverless_vpc_endpoint.classic,
    aws_vpc_endpoint.aoss_nextgen,
  ]
}

# ── D 방식 출발점: 로그 그룹 + 구독 필터 ──────────────────────────
resource "aws_cloudwatch_log_group" "app" {
  name              = "/${var.name}/app"
  retention_in_days = 1
}

resource "aws_iam_role" "cwlogs" {
  count = var.test_cwlogs ? 1 : 0

  name = "${var.name}-role-cwlogssub"
  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Principal = { Service = "logs.${var.region}.amazonaws.com" }
      Action    = "sts:AssumeRole"
      Condition = { StringLike = { "aws:SourceArn" = "arn:aws:logs:${var.region}:${data.aws_caller_identity.current.account_id}:*" } }
    }]
  })
}

resource "aws_iam_role_policy" "cwlogs" {
  count = var.test_cwlogs ? 1 : 0

  name = "put-firehose"
  role = aws_iam_role.cwlogs[0].id
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect   = "Allow"
      Action   = ["firehose:PutRecord", "firehose:PutRecordBatch"]
      Resource = aws_kinesis_firehose_delivery_stream.this["cwlogs"].arn
    }]
  })
}

resource "aws_cloudwatch_log_subscription_filter" "app" {
  count = var.test_cwlogs ? 1 : 0

  name            = "${var.name}-to-opensearch"
  log_group_name  = aws_cloudwatch_log_group.app.name
  filter_pattern  = ""
  destination_arn = aws_kinesis_firehose_delivery_stream.this["cwlogs"].arn
  role_arn        = aws_iam_role.cwlogs[0].arn

  depends_on = [aws_iam_role_policy.cwlogs]
}
