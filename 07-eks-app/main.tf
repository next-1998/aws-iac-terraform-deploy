############################################################
# 07-eks-app (서비스용 Pod)
#   지금은 EKS 접속 골격만: 04-eks·05-eks-node 계약 → kubernetes/helm provider (versions.tf) → 접속 확인
#   서비스(앱)가 올라갈 자리(namespace, 리소스 한도, 서비스 계정 등)는 README "정할 것" 결정 뒤 추가 (앱 배포는 CI/CD)
#   06-eks-pod 결과(/iac/<site>/06-eks-pod/platform)는 06-eks-pod가 계약을 만든 뒤 읽음
#   읽는 값: /iac/<site>/04-eks/cluster, /iac/<site>/05-eks-node/nodes
#   배치: module.eks_access[0].placement.svc (관리 노드가 따로 있으면 nodeSelector iac/role = svc)
############################################################

locals {
  enabled = var.eks_app_enabled
}

data "aws_region" "current" {}

# 04-eks·05-eks-node 계약 (없으면 ParameterNotFound로 plan 실패 → 앞 단계를 먼저 배포)
data "aws_ssm_parameter" "cluster" {
  count = local.enabled ? 1 : 0
  name  = "/iac/${var.site}/04-eks/cluster"
}

data "aws_ssm_parameter" "nodes" {
  count = local.enabled ? 1 : 0
  name  = "/iac/${var.site}/05-eks-node/nodes"
}

module "eks_access" {
  source = "../deployment/eks-k8s-access"
  count  = local.enabled ? 1 : 0

  cluster       = jsondecode(data.aws_ssm_parameter.cluster[0].insecure_value)
  nodes         = jsondecode(data.aws_ssm_parameter.nodes[0].insecure_value)
  region        = data.aws_region.current.region
  exec_role_arn = var.eks_exec_role_arn
}

locals {
  access_errors = try(module.eks_access[0].errors, [])
  access_ok     = local.enabled && length(local.access_errors) == 0
}

# 접속 확인: plan 때 API 서버 버전을 읽음 (주소·DNS·443·토큰·관리자 등록 중 하나라도 안 되면 여기서 실패)
# 계약 값 오류가 있으면 읽지 않음 → output cluster가 이유를 보여 주며 막음
data "kubernetes_server_version" "this" {
  count = local.access_ok ? 1 : 0
}
