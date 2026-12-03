############################################################
# OpenSearch 전송 권한 (eks_logs_to_opensearch = true일 때)
#   03-opensearch는 이 단계의 fluent-bit 역할을 알 수 없으므로(뒤 번호), 로그를 넣는 이 단계(05-eks-node)가 자기 data access 정책을 만듦
#   정책 <접두어>-os-eks<클러스터 키>: fluent-bit Pod Identity 역할 → 인덱스 <클러스터 이름>-* 생성·쓰기만
#   IAM 쪽 권한(aoss:APIAccessAll)은 eks-common fluentbit 역할 인라인 정책 (policies/pod-fluentbit.json.tftpl)
############################################################
locals {
  os_policy_name = local.enabled ? "${local.network.base.name_prefix}-os-eks${local.cluster.cluster_key}" : ""
}

module "opensearch_access" {
  source = "../../aws-iac-terraform-module/module/analytics/aws-opensearchserverless-workload/access-policy"
  count  = local.os_enabled && length(local.os_policy_name) <= 32 ? 1 : 0

  name        = local.os_policy_name
  description = "${local.np_eks} fluent-bit writes ${local.np_eks}-* indexes"
  policy = jsonencode([{
    Rules = [
      { ResourceType = "collection", Resource = ["collection/${local.opensearch.name}"], Permission = ["aoss:DescribeCollectionItems"] },
      { ResourceType = "index", Resource = ["index/${local.opensearch.name}/${local.np_eks}-*"], Permission = ["aoss:CreateIndex", "aoss:UpdateIndex", "aoss:DescribeIndex", "aoss:WriteDocument"] },
    ]
    Principal = [module.eks_pod_roles[0].role_arns["fluentbit"]]
  }])
}

output "opensearch_check" {
  description = "OpenSearch 전송 (eks_logs_to_opensearch)"
  value = local.os_enabled ? {
    collection = local.opensearch.name
    indexes    = [for t in local.fb_os_targets : "${t.prefix}-YYYY-MM-DD"]
    namespaces = length(var.eks_opensearch_namespaces) == 0 ? ["(모든 Pod)"] : var.eks_opensearch_namespaces
    policy     = local.os_policy_name
  } : null

  precondition {
    condition     = !(local.enabled && var.eks_logs_to_opensearch) || contains(keys(local.addons_enabled), "fluent-bit")
    error_message = "eks_logs_to_opensearch = true인데 fluent-bit addon이 꺼져 있습니다. src/addons.csv에서 fluent-bit를 켜거나 eks_logs_to_opensearch = false로 두세요."
  }
  precondition {
    condition     = !local.os_enabled || length(local.os_policy_name) <= 32
    error_message = "OpenSearch data access 정책 이름 ${local.os_policy_name}이 32자를 넘습니다. eks_cluster.key를 줄이세요."
  }
}
