variable "network" {
  description = "01-network contract (base, endpoints …)"
  type        = any
}

variable "name" {
  description = "stack 이름 s3-<키> (버킷 이름 <접두어>-s3-<키>-01)"
  type        = string
}

variable "kms_key_arn" {
  description = "기본 암호화 키 (00-bootstrap s3 키 또는 중앙 키). 이 키로만 올릴 수 있게 정책으로 막음"
  type        = string
}

variable "protect" {
  description = "보호(운영): 삭제 불가. 테스트(false)는 객체·버전까지 지우고 삭제"
  type        = bool
  default     = false
}

variable "backup" {
  description = "AWS Backup daily + pitr (태그 Backup-daily, Backup-pitr)"
  type        = bool
  default     = false
}

variable "noncurrent_days" {
  description = "이전 버전 보관 일수 (지나면 삭제). null이면 계속 보관"
  type        = number
  default     = 30
}

variable "transition_days" {
  description = "이 일수가 지난 객체를 storage_class로 이동. null이면 이동 안 함"
  type        = number
  default     = null
}

variable "storage_class" {
  description = "이동할 저장 등급 (STANDARD_IA, INTELLIGENT_TIERING, GLACIER_IR, GLACIER, DEEP_ARCHIVE)"
  type        = string
  default     = "STANDARD_IA"
}

variable "expiration_days" {
  description = "이 일수가 지난 객체를 삭제. null이면 삭제 안 함"
  type        = number
  default     = null
}

variable "object_lock" {
  description = "객체 잠금 (만들 때만 켤 수 있음). null이면 안 씀. { mode = GOVERNANCE | COMPLIANCE, days }"
  type = object({
    mode = string
    days = number
  })
  default = null
}

variable "cloudfront" {
  description = "CloudFront 원본으로 쓸지. true면 태그 Use-cloudfront = true (CloudFront 단계가 태그로 찾음)"
  type        = bool
  default     = false
}

variable "cloudfront_distribution_arns" {
  description = "이 버킷을 원본으로 쓰는 CloudFront 배포 ARN (CloudFront 단계가 Parameter Store에 남긴 값). 있으면 읽기 허용 문장 추가"
  type        = list(string)
  default     = []
}

variable "access_log" {
  description = "서버 접근 로그 (00-bootstrap 로그 버킷 <VPC>/s3/<버킷>/)"
  type        = bool
  default     = true
}

variable "log_bucket" {
  description = "접근 로그를 받을 버킷 이름 (00-bootstrap logs). null이면 접근 로그 없음"
  type        = string
  default     = null
}

variable "policy_json" {
  description = "접근 정책 JSON 내용 (테스트용). null이면 src/<name>.policy.json을 읽음 (없으면 접근 정책 없음)"
  type        = string
  default     = null
}

variable "common_tags" {
  type    = map(string)
  default = {}
}

variable "vpce_only" {
  description = "VPC 엔드포인트 전용 (기본 끔). true면 01-network S3 gateway endpoint로 오지 않은 요청을 거부 (예외: Terraform·백업·관리 역할, AWS 서비스)"
  type        = bool
  default     = false
}

variable "admin_role_arns" {
  description = "차단 예외로 넣을 사이트 관리 역할 (콘솔 관리자 등). Terraform 실행 역할과 AWS Backup 역할은 자동으로 들어감"
  type        = list(string)
  default     = []
}
