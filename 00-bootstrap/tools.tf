############################################################
# 도구 버킷 (계정 공통, 기본 생성)
#   폐쇄망 서버가 설치할 바이너리를 두는 곳 (예: EKS 관리 서버의 kubectl, helm, k9s, docker, awscli)
#   경로: <도구>/<버전>/<OS>-<아키텍처>/<파일>   예) kubectl/1.33.4/linux-amd64/kubectl
#   올리는 사람: 구축 담당자 (공식 배포처에서 받아 sha256 확인 후 업로드). 서버는 S3 gateway endpoint로 받음
#   암호화: s3 CMK. 버전 관리: 덮어써도 이전 파일이 남음 (이전 버전은 90일 뒤 삭제)
#   읽기 권한: 버킷 정책이 아니라 쓰는 서버의 IAM 역할에서 줌 (예: 03-compute ec2-eksadm)
############################################################
variable "create_tools_bucket" {
  description = "도구 버킷을 이 계정에 만들지 여부. EKS 관리 서버(03-compute ec2-eksadm)가 kubectl, helm, k9s, docker, awscli를 여기서 받음"
  type        = bool
  default     = true
}

variable "tools_bucket_name" {
  description = "도구 버킷 이름. null이면 <접두어>-s3-tools-01 (naming.tf)"
  type        = string
  default     = null
}

locals {
  tools_bucket = coalesce(var.tools_bucket_name, local.n.tools_bucket)
  tools        = var.create_tools_bucket ? { this = true } : {}
}

module "tools_bucket" {
  source   = "../../aws-iac-terraform-module/module/storage/aws-s3-workload/bucket"
  for_each = local.tools

  name            = local.tools_bucket
  prevent_destroy = local.protect.buckets
  force_destroy   = !local.protect.buckets # 보호하지 않을 때만 파일까지 지움

  common_tags = var.common_tags
  site        = local.tag.site
  stack       = local.tag.stack
  key_target  = "tools"
}

module "tools_versioning" {
  source   = "../../aws-iac-terraform-module/module/storage/aws-s3-workload/versioning"
  for_each = local.tools
  bucket   = module.tools_bucket[each.key].id
}

module "tools_encryption" {
  source      = "../../aws-iac-terraform-module/module/storage/aws-s3-workload/encryption"
  for_each    = local.tools
  bucket      = module.tools_bucket[each.key].id
  kms_key_arn = local.kms_key_arns.s3
}

module "tools_public_access_block" {
  source   = "../../aws-iac-terraform-module/module/storage/aws-s3-workload/public-access-block"
  for_each = local.tools
  bucket   = module.tools_bucket[each.key].id
}

module "tools_ownership" {
  source   = "../../aws-iac-terraform-module/module/storage/aws-s3-workload/ownership"
  for_each = local.tools
  bucket   = module.tools_bucket[each.key].id
}

module "tools_lifecycle" {
  source   = "../../aws-iac-terraform-module/module/storage/aws-s3-workload/lifecycle"
  for_each = local.tools
  bucket   = module.tools_bucket[each.key].id
  lifecycle_rules = [{
    id              = "noncurrent-versions"
    noncurrent_days = 90
  }]
}

# 기본 정책만 (HTTPS 전용, TLS 1.2 이상). 읽기 허용은 각 서버 IAM 역할
#   bucket을 공개 차단 결과(id = 버킷 이름)에서 받아 공개 차단 뒤에 정책이 붙게 함 (depends_on 대신 값 참조)
module "tools_policy" {
  source     = "../../aws-iac-terraform-module/module/storage/aws-s3-workload/policy"
  for_each   = local.tools
  bucket     = module.tools_public_access_block[each.key].id
  bucket_arn = module.tools_bucket[each.key].arn
}

# S3 서버 접근 로그 (로그는 항상 설정): <VPC>/s3/<버킷>/
module "tools_logging" {
  source   = "../../aws-iac-terraform-module/module/storage/aws-s3-workload/logging"
  for_each = var.create_log_bucket ? local.tools : {}

  bucket        = module.tools_bucket[each.key].id
  target_bucket = module.log_bucket["this"].id
  target_prefix = "${local.vpc_name}/s3/${local.tools_bucket}/"
}

output "tools_bucket" {
  description = "도구 버킷 (바이너리 경로: <도구>/<버전>/<OS>-<아키텍처>/<파일>)"
  value       = var.create_tools_bucket ? module.tools_bucket["this"].id : null
}
