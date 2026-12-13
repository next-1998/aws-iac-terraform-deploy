# keda 템플릿 정책 문 (KEDA scaler가 부르는 읽기 API만, 이 계정·리전)
locals {
  keda_arn = "arn:${data.aws_partition.current.partition}:%s:${data.aws_region.current.region}:${data.aws_caller_identity.current.account_id}:%s"
  keda_statement_map = {
    sqs = {
      Sid      = "SqsQueueLength"
      Effect   = "Allow"
      Action   = ["sqs:GetQueueAttributes", "sqs:GetQueueUrl"]
      Resource = format(local.keda_arn, "sqs", "*")
    }
    cloudwatch = {
      Sid      = "CloudWatchMetrics" # 지표 API는 리소스 지정 불가
      Effect   = "Allow"
      Action   = ["cloudwatch:GetMetricData", "cloudwatch:GetMetricStatistics", "cloudwatch:ListMetrics"]
      Resource = "*"
    }
    dynamodb = {
      Sid      = "DynamoDbRead"
      Effect   = "Allow"
      Action   = ["dynamodb:DescribeTable", "dynamodb:Query", "dynamodb:DescribeStream", "dynamodb:ListStreams"]
      Resource = [format(local.keda_arn, "dynamodb", "table/*")]
    }
    kinesis = {
      Sid      = "KinesisShards"
      Effect   = "Allow"
      Action   = ["kinesis:DescribeStreamSummary"]
      Resource = format(local.keda_arn, "kinesis", "stream/*")
    }
  }
  keda_statements = jsonencode([for s in sort(distinct(var.keda_scalers)) : local.keda_statement_map[s]])
}
