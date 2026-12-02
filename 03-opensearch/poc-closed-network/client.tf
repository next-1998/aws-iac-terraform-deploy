############################################################
# 테스트 EC2 (폐쇄 VPC 안): 부팅 때 src/poc_test.sh.tftpl을 실행해 결과를 /var/log/poc-result.log에 남김
#   1) 컬렉션 주소가 VPC 안에서 사설 IP로 풀리는지
#   2) Firehose(direct)에 직접 넣기 (한 줄 레코드 + 여러 줄을 묶은 레코드)
#   3) CloudWatch Logs에 넣기 → 구독 필터 → Firehose(cwlogs)
#   4) 몇 분 뒤 컬렉션을 SigV4로 조회해 문서가 들어왔는지
#   접속: Session Manager (ssm endpoint). 다시 실행: sudo /opt/poc/run.sh
############################################################
data "aws_ssm_parameter" "al2023" {
  name = "/aws/service/ami-amazon-linux-latest/al2023-ami-kernel-default-x86_64"
}

resource "aws_iam_role" "client" {
  name = "${var.name}-role-client"
  assume_role_policy = jsonencode({
    Version   = "2012-10-17"
    Statement = [{ Effect = "Allow", Principal = { Service = "ec2.amazonaws.com" }, Action = "sts:AssumeRole" }]
  })
}

resource "aws_iam_role_policy_attachment" "client_ssm" {
  role       = aws_iam_role.client.name
  policy_arn = "arn:aws:iam::aws:policy/AmazonSSMManagedInstanceCore"
}

resource "aws_iam_role_policy" "client" {
  name = "poc-test"
  role = aws_iam_role.client.id
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Effect   = "Allow"
        Action   = ["firehose:PutRecord", "firehose:PutRecordBatch"]
        Resource = aws_kinesis_firehose_delivery_stream.this["direct"].arn
      },
      {
        Effect   = "Allow"
        Action   = ["logs:CreateLogStream", "logs:PutLogEvents", "logs:DescribeLogStreams"]
        Resource = ["${aws_cloudwatch_log_group.app.arn}", "${aws_cloudwatch_log_group.app.arn}:*"]
      },
      {
        Effect   = "Allow"
        Action   = ["aoss:APIAccessAll"]
        Resource = aws_opensearchserverless_collection.this.arn
      },
    ]
  })
}

resource "aws_iam_instance_profile" "client" {
  name = "${var.name}-ipf-client"
  role = aws_iam_role.client.name
}

resource "aws_instance" "client" {
  ami                    = data.aws_ssm_parameter.al2023.insecure_value
  instance_type          = "t3.micro"
  subnet_id              = aws_subnet.private[local.azs[0]].id
  vpc_security_group_ids = [aws_security_group.client.id]
  iam_instance_profile   = aws_iam_instance_profile.client.name

  metadata_options {
    http_tokens = "required"
  }

  user_data = templatefile("${path.module}/src/poc_test.sh.tftpl", {
    region        = var.region
    endpoint      = aws_opensearchserverless_collection.this.collection_endpoint
    stream_direct = aws_kinesis_firehose_delivery_stream.this["direct"].name
    log_group     = aws_cloudwatch_log_group.app.name
    index_direct  = local.index_direct
    index_cwlogs  = local.index_cwlogs
    test_cwlogs   = var.test_cwlogs
  })
  user_data_replace_on_change = true

  tags = { Name = "${var.name}-ec2-client" }

  # 부팅 직후 테스트가 돌므로 경로가 모두 준비된 뒤 생성
  depends_on = [
    aws_vpc_endpoint.interface,
    aws_cloudwatch_log_subscription_filter.app,
    aws_iam_role_policy.client,
    aws_iam_role_policy_attachment.client_ssm,
  ]
}
