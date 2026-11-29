############################################################
# cache-core: ElastiCache 하나 (03-cache가 cache 항목마다 호출)
#   복제 그룹 <접두어>-cache-<키>-01 (Valkey/Redis, 클러스터 모드 끔): 원본 1 + 복제본 replicas개
#     복제본이 있으면 자동 장애 조치 + Multi-AZ
#   서브넷: cache-common이 정한 서브넷 그룹 (태그 Use-cache 서브넷 또는 내부 대역 cache 칸)
#   SG <접두어>-sg-cache<키>-01: 포트 ← 태그 Access-cache 서브넷 대역 + allowed_cidrs (기본 규칙)
#     + 설계 때 정한 규칙 src/cache-<키>.sg_rules.csv (sg 열: cache, 형식은 module/_sg_rules_csv/README.md)
#   암호화: 저장(캐시 키) + 전송 중(TLS) 항상. AUTH 토큰 = 이름 규칙 조합 (<접두어>-cache-<키>-01, tfvars에 넣지 않음)
#   백업: AWS Backup이 ElastiCache를 지원하지 않아 자체 스냅샷 (backup = true → 매일, backup_retention_days일 보관)
#   로그: slow-log, engine-log → CloudWatch /<VPC 이름>/cache/<이름>/<로그>
############################################################
locals {
  network   = var.common.network
  base      = local.network.base
  site      = local.base.site
  np        = local.base.name_prefix
  key       = replace(var.name, "-", "_")
  cache_key = trimprefix(var.name, "cache-")
  id        = "${local.np}-cache-${local.cache_key}-01"

  # AUTH 토큰: 이름 규칙 조합 (애플리케이션도 같은 규칙으로 알 수 있음. 비밀값을 tfvars·Git에 두지 않음)
  auth_token = local.id

  major         = split(".", var.engine_version)[0]
  engine_family = var.engine == "valkey" ? "valkey${local.major}" : "redis${local.major}"
  ver_code      = "${var.engine == "valkey" ? "vk" : "rd"}${local.major}"

  routing       = local.network.routing
  allowed_cidrs = distinct(concat(var.common.access_cidrs, coalesce(var.allowed_cidrs, [])))
  resource_tags = local.base.resource_tags
  log_types     = ["slow-log", "engine-log"]
}

module "sg" {
  source = "../../../aws-iac-terraform-module/module/security/aws-securitygroup-workload/security-group"

  name        = "${local.np}-sg-cache${local.cache_key}-01"
  description = "ElastiCache ${local.cache_key} (from Access-cache subnets and allowed_cidrs)"
  vpc_id      = local.base.vpc_id

  common_tags   = var.common_tags
  resource_tags = local.resource_tags
  site          = local.site
  stack         = var.name
  key_target    = local.key
}

module "parameter_group" {
  source = "../../../aws-iac-terraform-module/module/cache/aws-elasticache-workload/parameter-group"

  name       = "${local.np}-cache-pagrp-${local.ver_code}-${local.cache_key}-01" # 엔진·주버전 포함 (주버전을 바꾸면 새 파라미터 그룹)
  family     = local.engine_family
  parameters = var.parameters

  common_tags   = var.common_tags
  resource_tags = local.resource_tags
  site          = local.site
  stack         = var.name
  key_target    = local.key
}

# 로그 그룹 (보관 기간·암호화를 Terraform이 정함). 경로 규칙 /<VPC 이름>/<유형>/<리소스 이름>/<로그>
module "log" {
  source   = "../../../aws-iac-terraform-module/module/monitor_log/aws-cloudwatch-workload/loggroup"
  for_each = toset(local.log_types)

  name              = "/${local.base.vpc_name}/cache/${local.id}/${each.key}"
  retention_in_days = var.log_retention_days
  kms_key_id        = var.logs_kms_key_arn

  common_tags   = var.common_tags
  resource_tags = local.resource_tags
  site          = local.site
  stack         = var.name
  key_target    = "${local.key}_${replace(each.key, "-", "")}"
}

module "cache" {
  source = "../../../aws-iac-terraform-module/module/cache/aws-elasticache-workload/replication-group"

  replication_group_id = local.id
  engine               = var.engine
  engine_version       = var.engine_version
  node_type            = var.node_type
  port                 = var.port
  parameter_group_name = module.parameter_group.name
  replicas             = var.replicas

  subnet_group_name  = var.common.subnet_group_name
  security_group_ids = concat([module.sg.securitygroup_id], local.access_sg_ids) # 서비스 SG + 접근자 SG
  kms_key_id         = var.common.kms_key_arn
  auth_token         = local.auth_token

  maintenance_window       = var.common.windows.maintenance
  snapshot_window          = var.common.windows.snapshot
  snapshot_retention_limit = var.backup ? var.backup_retention_days : 0
  # 보호(운영): 삭제할 때 최종 스냅샷을 남김
  final_snapshot_identifier  = var.protect ? "${local.id}-final" : null
  snapshot_name              = var.snapshot_name
  auto_minor_version_upgrade = var.auto_minor_version_upgrade
  apply_immediately          = var.apply_immediately
  notification_topic_arn     = var.common.alarms.topic_arn

  # 로그 그룹을 먼저 만든 뒤 보냄 (모듈 결과 참조 → 순서 보장)
  log_delivery = { for t, lg in module.log : t => lg.name }

  common_tags   = var.common_tags
  resource_tags = local.resource_tags
  site          = local.site
  stack         = var.name
  key_target    = local.key
}
