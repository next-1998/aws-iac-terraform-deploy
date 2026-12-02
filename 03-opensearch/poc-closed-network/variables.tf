variable "region" {
  description = "테스트 리전"
  type        = string
  default     = "ap-northeast-2"
}

variable "name" {
  description = "리소스 이름 접두어 (소문자·숫자·하이픈, 짧게. 컬렉션 이름 3~32자)"
  type        = string
  default     = "ospoc"

  validation {
    condition     = can(regex("^[a-z][a-z0-9-]{1,15}$", var.name))
    error_message = "name은 소문자로 시작하는 소문자·숫자·하이픈 2~16자입니다."
  }
}

variable "vpc_cidr" {
  description = "테스트 전용 VPC 대역 (/24, AZ 2개에 /26씩). 인터넷 게이트웨이·NAT 없음"
  type        = string
  default     = "10.250.0.0/24"
}

variable "aoss_endpoint_type" {
  description = <<-EOT
    OpenSearch Serverless VPC endpoint 방식
      classic : OpenSearch Serverless가 관리하는 endpoint (aws_opensearchserverless_vpc_endpoint, private hosted zone 자동)
      nextgen : 일반 PrivateLink endpoint (com.amazonaws.<리전>.aoss-data, private DNS)
    두 방식을 각각 apply해서 결과를 비교
  EOT
  type        = string
  default     = "classic"

  validation {
    condition     = contains(["classic", "nextgen"], var.aoss_endpoint_type)
    error_message = "aoss_endpoint_type은 classic 또는 nextgen입니다."
  }
}

variable "test_cwlogs" {
  description = <<-EOT
    D 방식(CloudWatch Logs 구독 → Firehose → OpenSearch) 테스트 여부.
    2026-12-02 PoC 결과: Firehose가 OpenSearch(Serverless) 목적지에서 Decompression을 지원하지 않아 생성 실패
      "DecompressionProcessor is currently only supported for destination type S3, Splunk and Snowflake"
    → Lambda 없이는 D 불가. 기본 false (재확인할 때만 true)
  EOT
  type        = bool
  default     = false
}

variable "admin_principal_arns" {
  description = "결과를 콘솔·Dashboards에서 직접 볼 IAM 역할 ARN (선택). data access policy에 추가"
  type        = list(string)
  default     = []
}
