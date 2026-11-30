############################################################
# 로그 그룹 (Terraform이 미리 만듦: CMK, 보관 기간. 수집기에는 로그 그룹 생성 권한을 주지 않음)
#   컨트롤 플레인    /aws/eks/<클러스터>/cluster                       (AWS 고정 이름, 클러스터보다 먼저)
#   Container Insights /aws/containerinsights/<클러스터>/performance    (AWS 고정 이름, amazon-cloudwatch-observability 지표)
#   Pod 로그         /<VPC>/eks/<클러스터>/pod/<namespace>              (log_namespaces마다, fluent-bit)
#                    /<VPC>/eks/<클러스터>/pod/_others                  (목록에 없는 namespace)
#   노드 로그        /<VPC>/eks/<클러스터>/node                         (kubelet, containerd)
#   S3로 보내는 것은 00-bootstrap 계정 구독 (/aws/… → <VPC>/…, /<VPC>/… → <VPC>/…)
############################################################
locals {
  log_prefix = "/${local.base.vpc_name}/eks/${local.cluster_name}"
  log_groups = merge(
    { control_plane = "/aws/eks/${local.cluster_name}/cluster" },
    var.container_insights ? { performance = "/aws/containerinsights/${local.cluster_name}/performance" } : {},
    var.pod_logs ? merge(
      { for ns in var.log_namespaces : "pod_${ns}" => "${local.log_prefix}/pod/${ns}" },
      { pod__others = "${local.log_prefix}/pod/_others", node = "${local.log_prefix}/node" },
    ) : {},
  )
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
