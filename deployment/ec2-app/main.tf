############################################################
# ec2-app: EC2 용도 하나 (2026-12-18, ec2-was·ec2-webide를 합침)
#   용도 단위 : 서브넷 선택, SG 규칙(app·acc·alb, SG는 ec2-common이 만듦), IAM 역할·프로파일, Agent 로그 그룹,
#               ALB·대상 그룹·리스너·DNS·WAF, 자동 확장
#   서버 단위 : EC2(루트 디스크), 마운트 SSM 연결
#   디스크 단위: 데이터 볼륨, 연결, 자동 증설 알람
#   이름: 서버 <np>-ec2-<용도>-<NN>-<AZ>, SG <np>-sg-<용도>[acc|alb]-01, 역할 <np>-role-<용도>-01, ALB <np>-alb-<용도>-01
############################################################
locals {
  network = var.common.network
  base    = local.network.base
  routing = local.network.routing
  dns     = local.network.dns

  site = local.base.site
  np   = local.base.name_prefix
  p    = var.purpose

  # Stack 태그·ResourceKey (옛 ec2-<용도> 모듈과 같은 모양)
  name = "ec2-${var.purpose}"
  key  = "ec2_${var.purpose}"

  # 서버 묶음 (자동 확장 Agent 대상·지표 차원, 로그 그룹 경로)
  service_group = "${local.np}-ec2-${local.p}"
  resource_tags = local.base.resource_tags
  azs           = local.base.azs

  # AZ 약자 → AZ 이름
  az_by_letter = { for az, s in local.base.az_short : s => az }

  # 서버마다 AZ·이름·키
  servers = {
    for k, s in var.servers : k => merge(s, {
      az_name = s.az == null ? local.azs[0] : lookup(local.az_by_letter, s.az, local.azs[0])
      az_s    = s.az == null ? local.base.az_short[local.azs[0]] : s.az
      key     = "${local.key}_${s.nn}"
    })
  }

  # user_data: ec2-common SSH 포트 스크립트 (처음 만들 때만, 22면 없음)
  user_data = try(var.common.ssh_user_data, null)
}

############################################################
# 서브넷: 태그 Use-ec2-<용도> 서브넷이 모든 AZ에 있으면 그것, 없으면 ec2-common 서브넷 (Use-ec2 → 내부 대역 자기 서브넷)
#   일부 AZ에만 있거나 한 AZ에 여러 개면 plan에서 막음 (_subnet_use_lookup)
############################################################
module "subnet_use" {
  source = "../../../aws-iac-terraform-module/module/_subnet_use_lookup"
  count  = var.subnet_lookup ? 1 : 0

  label  = "EC2 서브넷 (${local.p})"
  vpc_id = local.base.vpc_id
  azs    = local.azs
  use    = "ec2-${local.p}"
  tier   = "private"
}

locals {
  purpose_subnet = try(module.subnet_use[0].found, false)
  subnet_ids     = local.purpose_subnet ? module.subnet_use[0].subnet_ids : var.common.subnet_ids
  # 서버 AZ에 서브넷이 없는 서버 (precondition)
  servers_without_subnet = [for k, s in local.servers : "${local.p}-${k}(${s.az_s})" if !contains(keys(local.subnet_ids), s.az_name)]
}

############################################################
# IAM 역할·정책·instance profile (용도마다 하나, 서버·확장 서버가 같이 씀)
############################################################
data "aws_partition" "current" {}

module "role" {
  source = "../../../aws-iac-terraform-module/module/security/aws-iam-workload/role"

  name               = "${local.np}-role-${local.p}-01"
  description        = "EC2 role for ${local.service_group}"
  assume_role_policy = templatefile("${path.module}/policies/ec2-trust.json.tftpl", {})

  common_tags   = var.common_tags
  resource_tags = local.resource_tags
  site          = local.site
  stack         = local.name
  key_target    = local.key
}

module "role_policy" {
  source = "../../../aws-iac-terraform-module/module/security/aws-iam-workload/role-policy-attachment"

  role_name = module.role.name
  # 필수 정책은 마지막에 합쳐서 덮어쓰거나 뺄 수 없게 함 (policies.csv 정책은 키 p<no>)
  policy_arns = merge(
    { for no, arn in var.policy_arns : "p${no}" => arn },
    {
      ssm              = "arn:${data.aws_partition.current.partition}:iam::aws:policy/AmazonSSMManagedInstanceCore"
      cloudwatch_agent = "arn:${data.aws_partition.current.partition}:iam::aws:policy/CloudWatchAgentServerPolicy"
    },
  )
}

# 로그 그룹은 Terraform이 만든 것만 씀 (Agent가 보관 기간 무기한·CMK 없는 로그 그룹을 만들지 못하게 거부)
module "role_policy_logs_guard" {
  source = "../../../aws-iac-terraform-module/module/security/aws-iam-workload/role-policy"

  role_name = module.role.name
  policies = {
    "${local.service_group}-logs-guard" = templatefile("${path.module}/policies/logs-guard.json.tftpl", {})
  }
}

module "instance_profile" {
  source = "../../../aws-iac-terraform-module/module/security/aws-iam-workload/instance-profile"

  name      = "${local.np}-ipf-${local.p}-01"
  role_name = module.role.name

  common_tags   = var.common_tags
  resource_tags = local.resource_tags
  site          = local.site
  stack         = local.name
  key_target    = local.key
}

############################################################
# 고정 서버 (servers 한 줄 = 한 대)
############################################################
# key pair (선택): 담당자가 미리 만든 key pair를 이름으로 지정 (Terraform은 키를 만들지 않음). 없는 이름이면 plan 실패
data "aws_key_pair" "this" {
  for_each = toset(compact([for s in var.servers : s.key_pair_name]))
  key_name = each.key
}

locals {
  # 서버에 붙는 SG: 공통 + 용도 + 연동(있을 때)
  server_sg_ids = concat(
    [var.common.common_sg_id, local.sg_ids.app],
    contains(keys(local.sg_ids), "acc") ? [local.sg_ids.acc] : [],
  )
}

module "ec2" {
  source   = "../../../aws-iac-terraform-module/module/computing/aws-instance-workload"
  for_each = local.servers

  name                 = "${local.np}-ec2-${local.p}-${each.value.nn}-${each.value.az_s}"
  root_volume_name     = "${local.np}-vol-${local.p}root-${each.value.nn}-${each.value.az_s}"
  iam_instance_profile = module.instance_profile.name
  key_name             = each.value.key_pair_name == null ? null : data.aws_key_pair.this[each.value.key_pair_name].key_name

  ami                    = each.value.ami
  instance_type          = each.value.instance_type
  subnet                 = lookup(local.subnet_ids, each.value.az_name, null)
  vpc_security_group_ids = local.server_sg_ids

  volume_size                = local.root_volume_size[each.key] # 자동 증설로 늘어난 실제 크기가 더 크면 그 값 (autogrow.tf)
  encrypted                  = true
  kms_key_id                 = var.kms_key_id
  root_delete_on_termination = !var.protect_volumes # 보호(운영)면 서버를 지워도 루트 볼륨은 남김

  user_data = local.user_data # 처음 만들 때만 (SSH 포트)

  common_tags = var.common_tags
  # 주말 중지 대상, 서비스 그룹(Agent 대상·지표 묶음), EBS 자동 증설 허용, 백업 플랜
  resource_tags = merge(local.resource_tags, {
    WEEKEND_STOP_ENABLE = tostring(each.value.weekend_stop)
    ServiceGroup        = local.service_group
  }, local.grow_server[each.key] ? { (local.grow_tag) = "true" } : {}, { for p in each.value.backup_plans : "Backup-${p}" => "true" })
  site       = local.site
  stack      = local.name
  key_target = each.value.key
}
