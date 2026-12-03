############################################################
# 컨트롤 플레인 로그 그룹 /aws/eks/<클러스터>/cluster (AWS 고정 이름, 클러스터보다 먼저: CMK, 보관 기간)
#   Pod·노드·Container Insights 로그 그룹은 05-eks-node (eks-node-common)
#   S3로 보내는 것은 00-bootstrap 계정 구독
############################################################
locals {
  log_groups = { control_plane = "/aws/eks/${local.cluster_name}/cluster" }
}

module "log_group" {
  source   = "../../../aws-iac-terraform-module/module/monitor_log/aws-cloudwatch-workload/loggroup"
  for_each = local.log_groups

  name              = each.value
  retention_in_days = var.log_retention_days
  kms_key_id        = var.logs_kms_key_arn

  common_tags   = var.common_tags
  resource_tags = local.resource_tags
  site          = local.site
  stack         = var.name
  key_target    = "eks${var.cluster_key}_${replace(each.key, "-", "_")}"
}
