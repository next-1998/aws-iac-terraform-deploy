############################################################
# EKS 클러스터 <np>-eks-<키>-01 + IRSA OIDC provider + access entry + 노드보다 먼저 깔 addon
#   순서는 값 참조로 맞춤 (depends_on 없이)
#     로그 그룹 → 클러스터   : 클러스터 이름을 로그 그룹 이름(/aws/eks/<이름>/cluster)에서 꺼냄
#     역할 정책 → 클러스터   : 역할 ARN을 정책 목록과 같이 참조
#     addon → 노드그룹       : 노드그룹이 이 단계 addon 출력의 클러스터 이름을 받음 (outputs.tf ready_cluster_name)
############################################################
locals {
  c             = var.common
  np            = local.c.np
  site          = local.c.site
  resource_tags = local.c.resource_tags

  cluster_name = trimsuffix(trimprefix(local.c.control_plane_log_group, "/aws/eks/"), "/cluster")
  role_arn     = length(local.c.cluster_role_policies) > 0 ? local.c.cluster_role : local.c.cluster_role
}

data "aws_partition" "current" {}

module "cluster" {
  source = "../../../aws-iac-terraform-module/module/container/aws-eks-workload/cluster"

  name                   = local.cluster_name
  role_arn               = local.role_arn
  kubernetes_version     = var.kubernetes_version
  subnet_ids             = local.c.control_plane_subnets
  security_group_ids     = [local.c.cluster_sg_id]
  endpoint_public_access = var.endpoint_public_access
  public_access_cidrs    = var.public_access_cidrs
  service_ipv4_cidr      = var.service_ipv4_cidr
  kms_key_arn            = local.c.kms_key_arn
  deletion_protection    = var.deletion_protection
  support_type           = var.support_type

  common_tags   = var.common_tags
  resource_tags = merge(local.resource_tags, var.backup_tags)
  site          = local.site
  stack         = var.name
  key_target    = "eks${local.c.cluster_key}"
}

# IRSA: 클러스터 OIDC issuer를 IAM에 등록 (Pod Identity를 못 쓰는 도구용)
module "oidc" {
  source = "../../../aws-iac-terraform-module/module/security/aws-iam-workload/oidc-provider"

  name = "${local.cluster_name}-oidc"
  url  = module.cluster.oidc_issuer

  common_tags   = var.common_tags
  resource_tags = local.resource_tags
  site          = local.site
  stack         = var.name
  key_target    = "eks${local.c.cluster_key}"
}

# 클러스터 관리자: Terraform 실행 역할(05-eks-node·06-eks-pod), EKS 관리 서버(eksadm), 사이트 관리자 역할
module "access_entry" {
  source   = "../../../aws-iac-terraform-module/module/container/aws-eks-workload/access-entry"
  for_each = var.cluster_admins

  cluster_name  = module.cluster.name
  principal_arn = each.value

  common_tags   = var.common_tags
  resource_tags = local.resource_tags
  site          = local.site
  stack         = var.name
  key_target    = "eks${local.c.cluster_key}_${each.key}"
}

module "access_policy" {
  source   = "../../../aws-iac-terraform-module/module/container/aws-eks-workload/access-policy-association"
  for_each = var.cluster_admins

  cluster_name  = module.cluster.name
  principal_arn = module.access_entry[each.key].principal_arn
  policy_arn    = "arn:${data.aws_partition.current.partition}:eks::aws:cluster-access-policy/AmazonEKSClusterAdminPolicy"
}

module "addon" {
  source   = "../../../aws-iac-terraform-module/module/container/aws-eks-workload/addon"
  for_each = var.addons

  cluster_name              = module.cluster.name
  addon_name                = each.key
  addon_version             = each.value.version
  configuration_values      = each.value.configuration_values
  pod_identity_associations = each.value.pod_identity

  common_tags   = var.common_tags
  resource_tags = local.resource_tags
  site          = local.site
  stack         = var.name
  key_target    = "eks${local.c.cluster_key}_${replace(each.key, "-", "_")}"
}
