############################################################
# 클러스터 CSV (선택): src/cluster.csv — 클러스터 한 줄
#   형식: src/cluster.example.csv, 열 설명은 src/README.md
#   tfvars eks_cluster와 CSV 중 한 곳에만 적음 (둘 다 있으면 plan에서 막힘)
#   여러 값은 ;로 구분 (admin_role_arns, backup_plans)
############################################################
variable "cluster_csv" {
  description = "클러스터 CSV 내용 (테스트용). null이면 src/cluster.csv를 읽음 (없으면 tfvars eks_cluster)"
  type        = string
  default     = null
}

locals {
  # Excel "CSV UTF-8" 저장 시 붙는 BOM과 Windows 줄바꿈 제거
  cluster_csv_text = trimprefix(replace(var.cluster_csv != null ? var.cluster_csv : module.cluster_csv_src.content, "\r\n", "\n"), "﻿")
  cluster_csv_all  = trimspace(local.cluster_csv_text) == "" ? [] : csvdecode(local.cluster_csv_text)
  cluster_csv_rows = [for r in local.cluster_csv_all : r if trimspace(join("", [for k, v in r : v if k != "memo"])) != ""] # 빈 행은 건너뜀
  cluster_from_csv = length(local.cluster_csv_rows) > 0

  csv_cell = { for k in ["key", "kubernetes_version", "service_ipv4_cidr", "support_type", "endpoint_public_access", "admin_role_arns", "backup_plans", "log_retention_days", "control_plane_node_group", "vpc_cni_version", "kube_proxy_version", "pod_identity_agent_version"] :
    k => local.cluster_from_csv ? trimspace(try(local.cluster_csv_rows[0][k], "")) : ""
  }
  csv_list = { for k in ["admin_role_arns", "backup_plans"] : k => [for x in split(";", local.csv_cell[k]) : trimspace(x) if trimspace(x) != ""] }

  cluster_csv_errors = !local.cluster_from_csv ? [] : concat(
    length(local.cluster_csv_rows) == 1 ? [] : ["클러스터는 한 줄만 적습니다 (지금 ${length(local.cluster_csv_rows)}줄)"],
    alltrue([for c in ["key", "kubernetes_version", "service_ipv4_cidr"] : contains(keys(local.cluster_csv_rows[0]), c)]) ? [] : ["필수 열 없음: key, kubernetes_version, service_ipv4_cidr (헤더 예: src/cluster.example.csv)"],
    var.eks_cluster == null ? [] : ["tfvars eks_cluster와 src/cluster.csv가 둘 다 있습니다. 한 곳에만 적으세요"],
    can(regex("^[a-z][a-z0-9]{0,9}$", local.csv_cell.key)) ? [] : ["key: 소문자로 시작하는 소문자·숫자 10자 이하"],
    can(regex("^1\\.[0-9]{2}$", local.csv_cell.kubernetes_version)) ? [] : ["kubernetes_version: 1.xx 형식 (예: 1.37)"],
    can(cidrhost(local.csv_cell.service_ipv4_cidr, 0)) ? [] : ["service_ipv4_cidr: CIDR 형식"],
    contains(["", "STANDARD", "EXTENDED"], upper(local.csv_cell.support_type)) ? [] : ["support_type: STANDARD 또는 EXTENDED"],
    contains(["", "true", "false"], lower(local.csv_cell.endpoint_public_access)) ? [] : ["endpoint_public_access: true 또는 false"],
    local.csv_cell.log_retention_days == "" || can(regex("^[1-9][0-9]*$", local.csv_cell.log_retention_days)) ? [] : ["log_retention_days: 1 이상 정수"],
    local.csv_cell.control_plane_node_group == "" || can(regex("^[a-z][a-z0-9]{0,9}$", local.csv_cell.control_plane_node_group)) ? [] : ["control_plane_node_group: 노드그룹 이름 형식"],
    [for k in ["vpc_cni_version", "kube_proxy_version", "pod_identity_agent_version"] : "${k}: vX.Y.Z-eksbuild.N 형식 또는 빈칸" if local.csv_cell[k] != "" && !can(regex("^v[0-9]+\\.[0-9]+\\.[0-9]+-eksbuild\\.[0-9]+$", local.csv_cell[k]))],
    [for a in local.csv_list.admin_role_arns : "admin_role_arns: IAM 역할 ARN이 아님 (${a})" if !can(regex("^arn:aws[a-z-]*:iam::[0-9]{12}:role/.+$", a))],
  )

  # 클러스터 설정: CSV가 있으면 CSV, 없으면 tfvars (빈칸은 tfvars 기본값과 같게)
  eks_cluster = local.cluster_from_csv && length(local.cluster_csv_errors) == 0 ? {
    key                        = local.csv_cell.key
    kubernetes_version         = local.csv_cell.kubernetes_version
    service_ipv4_cidr          = local.csv_cell.service_ipv4_cidr
    support_type               = local.csv_cell.support_type == "" ? "STANDARD" : upper(local.csv_cell.support_type)
    endpoint_public_access     = lower(local.csv_cell.endpoint_public_access) == "true"
    public_access_cidrs        = []
    admin_role_arns            = local.csv_list.admin_role_arns
    backup_plans               = local.csv_list.backup_plans
    log_retention_days         = local.csv_cell.log_retention_days == "" ? 14 : tonumber(local.csv_cell.log_retention_days)
    control_plane_node_group   = local.csv_cell.control_plane_node_group == "" ? "mgmt" : local.csv_cell.control_plane_node_group
    vpc_cni_version            = local.csv_cell.vpc_cni_version == "" ? null : local.csv_cell.vpc_cni_version
    kube_proxy_version         = local.csv_cell.kube_proxy_version == "" ? null : local.csv_cell.kube_proxy_version
    pod_identity_agent_version = local.csv_cell.pod_identity_agent_version == "" ? null : local.csv_cell.pod_identity_agent_version
  } : var.eks_cluster
}

# 환경별 파일: src/cluster.<environment>.csv → 없으면 src/cluster.csv (deployment/csv-file)
module "cluster_csv_src" {
  source      = "../deployment/csv-file"
  path        = "${path.module}/src/cluster.csv"
  environment = var.environment
  label       = "04-eks/src"
}
