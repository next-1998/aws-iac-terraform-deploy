############################################################
# 클러스터 IAM 역할 <np>-role-eks<키>-01
#   AmazonEKSClusterPolicy + secrets 암호화 키 사용 권한 (policies/eks-kms.json.tftpl)
#   노드 역할은 노드그룹마다 (eks-nodegroup), Pod 권한은 Pod Identity 역할 (eks-pod-roles, 앱은 06-eks-pod)
############################################################
data "aws_partition" "current" {}

module "cluster_role" {
  source = "../../../aws-iac-terraform-module/module/security/aws-iam-workload/role"

  name               = "${local.np}-role-eks${var.cluster_key}-01"
  description        = "EKS cluster role for ${local.cluster_name}"
  assume_role_policy = templatefile("${path.module}/policies/eks-trust.json.tftpl", {})

  common_tags   = var.common_tags
  resource_tags = local.resource_tags
  site          = local.site
  stack         = var.name
  key_target    = "eks${var.cluster_key}"
}

module "cluster_role_policy" {
  source = "../../../aws-iac-terraform-module/module/security/aws-iam-workload/role-policy-attachment"

  role_name = module.cluster_role.name
  policy_arns = {
    cluster = "arn:${data.aws_partition.current.partition}:iam::aws:policy/AmazonEKSClusterPolicy"
  }
}

module "cluster_role_kms" {
  source = "../../../aws-iac-terraform-module/module/security/aws-iam-workload/role-policy"

  role_name = module.cluster_role.name
  policies = {
    "${local.np}-eks${var.cluster_key}-kms" = templatefile("${path.module}/policies/eks-kms.json.tftpl", { kms_key_arn = local.eks_kms_key_arn })
  }
}
