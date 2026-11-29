############################################################
# EC2 role, 정책 연결, instance profile (1차 조합: EC2를 만들 때 필요한 IAM)
############################################################

data "aws_partition" "current" {}

module "role" {
  source = "../../../aws-iac-terraform-module/module/security/aws-iam-workload/role"

  name               = "${local.np}-role-${local.purpose}-01"
  description        = "EC2 role for ${local.prefix}"
  assume_role_policy = templatefile("${path.module}/policies/ec2-trust.json.tftpl", {})

  common_tags   = var.common_tags
  resource_tags = local.resource_tags
  site          = local.site
  stack         = var.name
  key_target    = local.key
}

module "role_policy" {
  source = "../../../aws-iac-terraform-module/module/security/aws-iam-workload/role-policy-attachment"

  role_name = module.role.name
  # 필수 정책은 마지막에 합쳐서 var.policy_arns로 덮어쓰거나 뺄 수 없게 함
  #   ssm              : Session Manager 접속, 패치
  #   cloudwatch_agent : CloudWatch Agent 지표·로그 전송 (필수)
  #   administrator    : EKS 관리 서버는 가장 높은 권한 (EKS 외 다른 리소스도 이 서버에서 관리. 서버 접근은 접근자 SG로 관리자·프로젝트 수행원만)
  policy_arns = merge(
    var.policy_arns,
    {
      ssm              = "arn:${data.aws_partition.current.partition}:iam::aws:policy/AmazonSSMManagedInstanceCore"
      cloudwatch_agent = "arn:${data.aws_partition.current.partition}:iam::aws:policy/CloudWatchAgentServerPolicy"
      administrator    = "arn:${data.aws_partition.current.partition}:iam::aws:policy/AdministratorAccess"
    },
  )
}
# 로그 그룹은 Terraform이 미리 만든 것만 씀 (보안 기본값)
#   CloudWatchAgentServerPolicy에는 로그 그룹 생성·보관 기간 변경 권한이 있어,
#   설정이 어긋나면 Agent가 보관 기간 무기한·CMK 없는 로그 그룹을 만들 수 있음 → 명시적으로 거부
module "role_policy_logs_guard" {
  source = "../../../aws-iac-terraform-module/module/security/aws-iam-workload/role-policy"

  role_name = module.role.name
  policies = {
    "${local.prefix}-logs-guard" = templatefile("${path.module}/policies/logs-guard.json.tftpl", {})
  }
}

# EKS 관리 서버 권한: 도구 버킷 읽기(설치할 도구 경로만, SSM Agent가 받음) + 복호화(S3 경유만) + EKS 클러스터 조회
#   클러스터 안의 권한(kubectl)은 04-eks가 access entry로 이 역할을 등록해서 줌
module "role_policy_eksadm" {
  source = "../../../aws-iac-terraform-module/module/security/aws-iam-workload/role-policy"

  role_name = module.role.name
  policies = {
    "${local.prefix}-eksadm" = templatefile("${path.module}/policies/eksadm.json.tftpl", {
      partition   = data.aws_partition.current.partition
      region      = data.aws_region.current.region
      bucket      = var.tools_bucket
      tools       = sort(keys(var.tools))
      kms_key_arn = var.tools_kms_key_arn
    })
  }
}

module "instance_profile" {
  source = "../../../aws-iac-terraform-module/module/security/aws-iam-workload/instance-profile"

  name      = "${local.np}-ipf-${local.purpose}-01"
  role_name = module.role.name

  common_tags   = var.common_tags
  resource_tags = local.resource_tags
  site          = local.site
  stack         = var.name
  key_target    = local.key
}
