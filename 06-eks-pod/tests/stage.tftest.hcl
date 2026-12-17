# 06-eks-pod 단계 루트 검사 (plan만, mock provider). terraform.tfvars 값을 사용합니다.
# 앞 단계가 남긴 Parameter Store 값(04-eks 클러스터, 05-eks-node 노드 계약)은 아래 override_data로 대신합니다.
mock_provider "aws" {
  mock_data "aws_region" {
    defaults = { region = "ap-northeast-2" }
  }
  mock_data "aws_caller_identity" {
    defaults = { account_id = "111111111111" }
  }
  mock_data "aws_partition" {
    defaults = { partition = "aws" }
  }
  mock_data "aws_ecr_authorization_token" {
    defaults = { user_name = "AWS", password = "token", proxy_endpoint = "https://111111111111.dkr.ecr.ap-northeast-2.amazonaws.com" }
  }
}

mock_provider "kubernetes" {
  mock_data "kubernetes_server_version" {
    defaults = { version = "v1.37.1-eks-abc", major = "1", minor = "37" }
  }
}

mock_provider "helm" {}

override_data {
  target = data.aws_ssm_parameter.cluster[0]
  values = { insecure_value = "{\"cluster_name\":\"hw-iac-dev-an2-eks-main-01\",\"name\":\"hw-iac-dev-an2-eks-main-01\",\"arn\":\"arn:aws:eks:ap-northeast-2:111111111111:cluster/hw-iac-dev-an2-eks-main-01\",\"version\":\"1.37\",\"endpoint\":\"https://MOCK.gr7.ap-northeast-2.eks.amazonaws.com\",\"certificate_authority\":\"Q0E=\",\"oidc_provider_arn\":\"arn:aws:iam::111111111111:oidc-provider/oidc.eks.ap-northeast-2.amazonaws.com/id/MOCK\",\"oidc_provider\":\"oidc.eks.ap-northeast-2.amazonaws.com/id/MOCK\"}" }
}

# LB Controller는 필수 (06을 켜면 항상) → 모든 run의 기본: 같은 계정 ECR, VPC 계약, LB Controller 이미지·차트 반입됨
#   레지스트리 없음을 보는 run은 image_registry = null, 저장소 목록을 바꾸는 run은 LB Controller 저장소를 같이 넣음
variables {
  image_registry = "111111111111.dkr.ecr.ap-northeast-2.amazonaws.com/hw-iac"
}

override_data {
  target = data.aws_ssm_parameter.network_base[0]
  values = { insecure_value = "{\"vpc_id\":\"vpc-0123\",\"name_prefix\":\"hw-iac-dev-an2\"}" }
}

override_data {
  target = module.image_check[0].data.aws_ecr_repositories.this[0]
  values = { names = ["hw-iac/ecr-public/eks/aws-load-balancer-controller", "hw-iac/charts/aws-load-balancer-controller"] }
}

override_data {
  target = module.image_check[0].data.aws_ecr_images.this["hw-iac/ecr-public/eks/aws-load-balancer-controller"]
  values = { image_ids = [{ image_tag = "v3.7.1", image_digest = "sha256:a" }] }
}

override_data {
  target = module.image_check[0].data.aws_ecr_images.this["hw-iac/charts/aws-load-balancer-controller"]
  values = { image_ids = [{ image_tag = "3.7.1", image_digest = "sha256:b" }] }
}

# 관리 노드가 따로 있는 클러스터 (mgmt + svc 노드그룹)
override_data {
  target = data.aws_ssm_parameter.nodes[0]
  values = { insecure_value = "{\"cluster_name\":\"hw-iac-dev-an2-eks-main-01\",\"placement\":{\"separated\":true,\"label_key\":\"iac/role\",\"mgmt_selector\":{\"iac/role\":\"mgmt\"},\"svc_selector\":{\"iac/role\":\"svc\"},\"mgmt_tolerations\":[{\"key\":\"CriticalAddonsOnly\",\"operator\":\"Exists\",\"effect\":\"NoSchedule\"}],\"mgmt_taint\":\"CriticalAddonsOnly=true:NoSchedule\"}}" }
}

run "off_by_default" {
  command = plan

  assert {
    condition     = length(data.aws_ssm_parameter.cluster) == 0 && length(module.eks_access) == 0 && length(data.kubernetes_server_version.this) == 0
    error_message = "기본값(eks_pod_enabled = false)에서는 계약을 읽거나 접속하지 않아야 합니다."
  }
  assert {
    condition     = output.cluster == null && output.placement == null
    error_message = "꺼져 있으면 출력이 null이어야 합니다."
  }
}

run "connects_with_contract" {
  command = plan

  variables {
    eks_pod_enabled = true
  }

  assert {
    condition     = module.eks_access[0].connection.host == "https://MOCK.gr7.ap-northeast-2.eks.amazonaws.com"
    error_message = "접속 주소는 04-eks 계약 endpoint여야 합니다."
  }
  assert {
    condition     = module.eks_access[0].connection.cluster_ca_certificate == "CA"
    error_message = "CA는 base64를 풀어서 넘겨야 합니다."
  }
  assert {
    condition     = module.eks_access[0].connection.exec.args == ["eks", "get-token", "--cluster-name", "hw-iac-dev-an2-eks-main-01", "--region", "ap-northeast-2", "--output", "json"]
    error_message = "토큰은 aws eks get-token --cluster-name <클러스터> --region <리전>으로 받아야 합니다 (역할 지정 없음)."
  }
  assert {
    condition     = output.cluster.name == "hw-iac-dev-an2-eks-main-01" && output.cluster.server_version == "v1.37.1-eks-abc"
    error_message = "출력 cluster에 클러스터 이름과 API 서버 버전이 있어야 합니다."
  }
  assert {
    condition     = length(output.placement.mgmt.node_selector) == 1 && output.placement.mgmt.node_selector["iac/role"] == "mgmt" && length(output.placement.mgmt.tolerations) == 1 && output.placement.mgmt.tolerations[0].key == "CriticalAddonsOnly"
    error_message = "관리 노드가 따로 있으면 관리용 Pod는 nodeSelector iac/role = mgmt + CriticalAddonsOnly toleration이어야 합니다."
  }
  assert {
    condition     = length(output.placement.svc.node_selector) == 1 && output.placement.svc.node_selector["iac/role"] == "svc" && length(output.placement.svc.tolerations) == 0
    error_message = "관리 노드가 따로 있으면 서비스용 Pod는 nodeSelector iac/role = svc만 있어야 합니다."
  }
  assert {
    # LB Controller는 필수: 다른 구성요소를 하나도 켜지 않아도 설치 (2026-12-14 사용자 결정)
    condition     = length(module.platform) == 1 && module.platform[0].platform.ingress_class == "alb" && module.platform[0].platform.lb_controller.image_tag == "v3.7.1"
    error_message = "06을 켜면 LB Controller가 항상 있어야 합니다: ${jsonencode(local.platform_errors)}"
  }
}

run "exec_role_adds_role_arn" {
  command = plan

  variables {
    eks_pod_enabled   = true
    eks_exec_role_arn = "arn:aws:iam::111111111111:role/role-eks-deployer"
  }

  assert {
    condition     = slice(module.eks_access[0].connection.exec.args, 8, 10) == ["--role-arn", "arn:aws:iam::111111111111:role/role-eks-deployer"]
    error_message = "eks_exec_role_arn을 넣으면 get-token에 --role-arn이 붙어야 합니다."
  }
}

run "shared_nodes_no_placement" {
  command = plan

  variables {
    eks_pod_enabled = true
  }

  # mgmt 칸 노드그룹만 있는 클러스터 → 같은 노드 공유
  override_data {
    target = data.aws_ssm_parameter.nodes[0]
    values = { insecure_value = "{\"cluster_name\":\"hw-iac-dev-an2-eks-main-01\",\"placement\":{\"separated\":false,\"label_key\":\"iac/role\",\"mgmt_selector\":{},\"svc_selector\":{},\"mgmt_tolerations\":[],\"mgmt_taint\":null}}" }
  }

  assert {
    condition     = !output.placement.separated && length(output.placement.mgmt.node_selector) == 0 && length(output.placement.mgmt.tolerations) == 0 && length(output.placement.svc.node_selector) == 0
    error_message = "관리 노드가 따로 없으면 배치 값이 모두 비어야 합니다."
  }
}

run "reject_nodes_of_other_cluster" {
  command = plan

  variables {
    eks_pod_enabled = true
  }

  override_data {
    target = data.aws_ssm_parameter.nodes[0]
    values = { insecure_value = "{\"cluster_name\":\"other-cluster\",\"placement\":{\"separated\":false}}" }
  }

  expect_failures = [output.cluster]
}

run "reject_bad_exec_role" {
  command = plan

  variables {
    eks_pod_enabled   = true
    eks_exec_role_arn = "role-eks-deployer"
  }

  expect_failures = [output.cluster]
}

############################################################
# 기반 구성요소 (platform.tf)
############################################################

run "base_components_all_on" {
  # gp3·EFS StorageClass, LB Controller(oci 차트), PriorityClass, Pod Security. 같은 계정 ECR에 이미지·차트가 있음
  command = plan

  variables {
    eks_pod_enabled  = true
    image_registry   = "111111111111.dkr.ecr.ap-northeast-2.amazonaws.com/hw-iac"
    storage_classes  = { gp3 = { enabled = true }, efs = { enabled = true } }
    priority_classes = { enabled = true }
    pod_security     = { enabled = true, namespaces = ["app-a"] }
  }

  override_data {
    target = data.aws_ssm_parameter.nodes[0]
    values = { insecure_value = "{\"cluster_name\":\"hw-iac-dev-an2-eks-main-01\",\"addons\":{\"aws-ebs-csi-driver\":{},\"aws-efs-csi-driver\":{}},\"placement\":{\"separated\":true,\"label_key\":\"iac/role\",\"mgmt_selector\":{\"iac/role\":\"mgmt\"},\"svc_selector\":{\"iac/role\":\"svc\"},\"mgmt_tolerations\":[{\"key\":\"CriticalAddonsOnly\",\"operator\":\"Exists\",\"effect\":\"NoSchedule\"}],\"mgmt_taint\":\"CriticalAddonsOnly=true:NoSchedule\"}}" }
  }
  override_data {
    target = data.aws_ssm_parameter.network_base[0]
    values = { insecure_value = "{\"vpc_id\":\"vpc-0123\",\"name_prefix\":\"hw-iac-dev-an2\"}" }
  }
  override_data {
    target = data.aws_ssm_parameter.bootstrap_kms[0]
    values = { insecure_value = "{\"key_arns\":{\"ebs\":\"arn:aws:kms:ap-northeast-2:111111111111:key/ebs\"}}" }
  }
  override_data {
    target = data.aws_ssm_parameter.efs[0]
    values = { insecure_value = "{\"main\":{\"id\":\"fs-0123\"}}" }
  }
  override_data {
    target = module.image_check[0].data.aws_ecr_repositories.this[0]
    values = { names = ["hw-iac/ecr-public/eks/aws-load-balancer-controller", "hw-iac/charts/aws-load-balancer-controller"] }
  }
  override_data {
    target = module.image_check[0].data.aws_ecr_images.this["hw-iac/ecr-public/eks/aws-load-balancer-controller"]
    values = { image_ids = [{ image_tag = "v3.7.1", image_digest = "sha256:a" }] }
  }
  override_data {
    target = module.image_check[0].data.aws_ecr_images.this["hw-iac/charts/aws-load-balancer-controller"]
    values = { image_ids = [{ image_tag = "3.7.1", image_digest = "sha256:b" }] }
  }

  assert {
    condition     = length(local.platform_errors) == 0 && length(module.platform) == 1 && length(module.contract) == 1
    error_message = "오류 없이 만들어야 합니다: ${jsonencode(local.platform_errors)}"
  }
  assert {
    condition     = module.platform[0].platform.default_storage_class == "gp3" && module.platform[0].platform.efs_storage_class == "efs" && module.platform[0].platform.ingress_class == "alb"
    error_message = "StorageClass·IngressClass: ${jsonencode(module.platform[0].platform)}"
  }
  assert {
    condition     = jsonencode(sort(module.platform[0].platform.priority_classes)) == jsonencode(["iac-platform", "iac-service-high"]) && module.platform[0].platform.pod_security.enforce == "baseline"
    error_message = "PriorityClass·Pod Security: ${jsonencode(module.platform[0].platform)}"
  }
  assert {
    condition     = output.images.verified && output.images.refs["image:lbc"] == "ecr-public/eks/aws-load-balancer-controller:v3.7.1" && output.images.refs["chart:lbc"] == "charts/aws-load-balancer-controller:3.7.1"
    error_message = "이미지 목록: ${jsonencode(output.images)}"
  }
  assert {
    condition     = local.ref_repo["image:lbc"].repo == "hw-iac/ecr-public/eks/aws-load-balancer-controller" && local.ecr_prefix == "hw-iac"
    error_message = "ECR 저장소 이름은 <접두어>/<경로>여야 합니다."
  }
  assert {
    condition     = module.platform[0].settings.lbc_values.image.repository == "111111111111.dkr.ecr.ap-northeast-2.amazonaws.com/hw-iac/ecr-public/eks/aws-load-balancer-controller" && module.platform[0].settings.lbc_values.nodeSelector["iac/role"] == "mgmt" && module.platform[0].settings.lbc_values.priorityClassName == "iac-platform" && module.platform[0].settings.lbc_values.vpcId == "vpc-0123"
    error_message = "LB Controller 값: ${jsonencode(module.platform[0].settings.lbc_values)}"
  }
  assert {
    condition     = module.platform[0].settings.lbc_chart.repository == "oci://111111111111.dkr.ecr.ap-northeast-2.amazonaws.com/hw-iac/charts" && module.platform[0].settings.gp3_parameters.kmsKeyId == "arn:aws:kms:ap-northeast-2:111111111111:key/ebs" && module.platform[0].settings.efs_parameters.fileSystemId == "fs-0123"
    error_message = "차트 주소·StorageClass 값이 다릅니다."
  }
  assert {
    # 2026-12-14 실계정: 토큰을 helm_release에 넣으면 plan마다 업그레이드 → provider registries로, 업그레이드 때 webhook 인증서 유지
    condition     = jsonencode(local.chart_registries) == jsonencode([{ url = "oci://111111111111.dkr.ecr.ap-northeast-2.amazonaws.com", username = "AWS", password = "token" }]) && module.platform[0].settings.lbc_values.keepTLSSecret
    error_message = "ECR 인증은 helm provider registries, LB Controller keepTLSSecret = true: ${jsonencode(module.platform[0].settings.lbc_values)}"
  }
}

run "missing_image_blocks" {
  # 이미지 태그가 저장소에 없으면 만들지 않고 막음
  command = plan

  variables {
    eks_pod_enabled = true
    image_registry  = "111111111111.dkr.ecr.ap-northeast-2.amazonaws.com/hw-iac"
  }

  override_data {
    target = data.aws_ssm_parameter.network_base[0]
    values = { insecure_value = "{\"vpc_id\":\"vpc-0123\",\"name_prefix\":\"hw-iac-dev-an2\"}" }
  }
  override_data {
    target = module.image_check[0].data.aws_ecr_repositories.this[0]
    values = { names = ["hw-iac/ecr-public/eks/aws-load-balancer-controller"] }
  }
  override_data {
    target = module.image_check[0].data.aws_ecr_images.this["hw-iac/ecr-public/eks/aws-load-balancer-controller"]
    values = { image_ids = [{ image_tag = "v3.6.0", image_digest = "sha256:a" }] }
  }

  assert {
    condition     = jsonencode(local.missing_refs) == jsonencode(["hw-iac/charts/aws-load-balancer-controller:3.7.1", "hw-iac/ecr-public/eks/aws-load-balancer-controller:v3.7.1"]) && length(module.platform) == 0
    error_message = "없는 이미지·차트: ${jsonencode(local.missing_refs)}"
  }
  expect_failures = [output.platform]
}

run "no_registry_blocks" {
  command = plan

  variables {
    eks_pod_enabled = true
    image_registry  = null # 파일 기본값을 지움
  }

  override_data {
    target = data.aws_ssm_parameter.network_base[0]
    values = { insecure_value = "{\"vpc_id\":\"vpc-0123\",\"name_prefix\":\"hw-iac-dev-an2\"}" }
  }

  expect_failures = [output.platform]
}

run "gp3_without_ebs_addon_blocks" {
  # 파일 위 기본 노드 계약에는 addon이 없음
  command = plan

  variables {
    eks_pod_enabled = true
    storage_classes = { gp3 = { enabled = true } }
  }

  override_data {
    target = data.aws_ssm_parameter.network_base[0]
    values = { insecure_value = "{\"vpc_id\":\"vpc-0123\",\"name_prefix\":\"hw-iac-dev-an2\"}" }
  }
  override_data {
    target = data.aws_ssm_parameter.bootstrap_kms[0]
    values = { insecure_value = "{\"key_arns\":{\"ebs\":\"arn:aws:kms:ap-northeast-2:111111111111:key/ebs\"}}" }
  }

  expect_failures = [output.platform]
}

run "efs_needs_key_when_several" {
  command = plan

  variables {
    eks_pod_enabled = true
    storage_classes = { efs = { enabled = true } }
  }

  override_data {
    target = data.aws_ssm_parameter.nodes[0]
    values = { insecure_value = "{\"cluster_name\":\"hw-iac-dev-an2-eks-main-01\",\"addons\":{\"aws-efs-csi-driver\":{}},\"placement\":{\"separated\":false}}" }
  }
  override_data {
    target = data.aws_ssm_parameter.network_base[0]
    values = { insecure_value = "{\"vpc_id\":\"vpc-0123\",\"name_prefix\":\"hw-iac-dev-an2\"}" }
  }
  override_data {
    target = data.aws_ssm_parameter.efs[0]
    values = { insecure_value = "{\"main\":{\"id\":\"fs-1\"},\"logs\":{\"id\":\"fs-2\"}}" }
  }

  expect_failures = [output.platform]
}

run "other_registry_local_chart_missing" {
  # ECR이 아닌 레지스트리: 이미지 확인 안 함(check 경고), 로컬 차트 파일이 없으면 막음
  command = plan

  variables {
    eks_pod_enabled = true
    image_registry  = "harbor.example.internal/iac"
    chart_source    = "local"
  }

  override_data {
    target = data.aws_ssm_parameter.network_base[0]
    values = { insecure_value = "{\"vpc_id\":\"vpc-0123\",\"name_prefix\":\"hw-iac-dev-an2\"}" }
  }

  assert {
    condition     = !local.checked && !module.image_check[0].is_ecr && output.images.charts.lbc == "./charts/aws-load-balancer-controller-3.7.1.tgz"
    error_message = "다른 레지스트리는 ECR 조회를 하지 않고, 로컬 차트 경로를 보여야 합니다: ${jsonencode(output.images)}"
  }
  expect_failures = [output.platform, check.images_not_verified]
}

run "system_namespace_rejected" {
  command = plan

  variables {
    pod_security = { enabled = true, namespaces = ["kube-system"] }
  }

  expect_failures = [var.pod_security]
}

############################################################
# 노드 확장 (node_autoscaler)
############################################################

run "cluster_autoscaler_on" {
  command = plan

  variables {
    eks_pod_enabled = true
    image_registry  = "111111111111.dkr.ecr.ap-northeast-2.amazonaws.com/hw-iac"
    node_autoscaler = "cluster-autoscaler"
  }

  override_data {
    target = data.aws_ssm_parameter.network_base[0]
    values = { insecure_value = "{\"vpc_id\":\"vpc-0123\",\"name_prefix\":\"hw-iac-dev-an2\",\"enable_public\":false}" }
  }
  override_data {
    target = data.aws_ssm_parameter.network_endpoints[0]
    values = { insecure_value = "{\"interface\":[\"ec2\",\"eks\",\"sts\",\"autoscaling\"]}" }
  }
  override_data {
    target = module.image_check[0].data.aws_ecr_repositories.this[0]
    values = { names = ["hw-iac/ecr-public/eks/aws-load-balancer-controller", "hw-iac/charts/aws-load-balancer-controller", "hw-iac/k8s/autoscaling/cluster-autoscaler", "hw-iac/charts/cluster-autoscaler"] }
  }
  override_data {
    target = module.image_check[0].data.aws_ecr_images.this["hw-iac/k8s/autoscaling/cluster-autoscaler"]
    values = { image_ids = [{ image_tag = "v1.37.0", image_digest = "sha256:a" }] }
  }
  override_data {
    target = module.image_check[0].data.aws_ecr_images.this["hw-iac/charts/cluster-autoscaler"]
    values = { image_ids = [{ image_tag = "9.61.0", image_digest = "sha256:b" }] }
  }

  assert {
    condition     = length(local.platform_errors) == 0 && module.platform[0].platform.node_autoscaler == "cluster-autoscaler"
    error_message = "오류 없이 만들어야 합니다: ${jsonencode(local.platform_errors)}"
  }
  assert {
    condition     = module.platform[0].settings.ca_values.autoDiscovery.clusterName == "hw-iac-dev-an2-eks-main-01" && module.platform[0].settings.ca_values.image.repository == "111111111111.dkr.ecr.ap-northeast-2.amazonaws.com/hw-iac/k8s/autoscaling/cluster-autoscaler" && module.platform[0].settings.ca_values.rbac.serviceAccount.name == "cluster-autoscaler" && module.platform[0].settings.ca_values.nodeSelector["iac/role"] == "mgmt"
    error_message = "Cluster Autoscaler 값: ${jsonencode(module.platform[0].settings.ca_values)}"
  }
  assert {
    condition     = module.platform[0].settings.ca_chart.repository == "oci://111111111111.dkr.ecr.ap-northeast-2.amazonaws.com/hw-iac/charts" && module.platform[0].settings.ca_chart.version == "9.61.0" && module.platform[0].settings.lbc_values.image.tag == "v3.7.1"
    error_message = "차트: ${jsonencode(module.platform[0].settings.ca_chart)}"
  }
}

run "cluster_autoscaler_without_endpoint_blocks" {
  command = plan

  variables {
    eks_pod_enabled = true
    image_registry  = "harbor.example.internal/iac"
    chart_source    = "local"
    node_autoscaler = "cluster-autoscaler"
  }

  override_data {
    target = data.aws_ssm_parameter.network_base[0]
    values = { insecure_value = "{\"vpc_id\":\"vpc-0123\",\"name_prefix\":\"hw-iac-dev-an2\",\"enable_public\":false}" }
  }
  override_data {
    target = data.aws_ssm_parameter.network_endpoints[0]
    values = { insecure_value = "{\"interface\":[\"ec2\",\"eks\",\"sts\"]}" }
  }

  assert {
    condition     = jsonencode(local.ca_missing_ep) == jsonencode(["autoscaling"])
    error_message = "autoscaling endpoint가 없다고 나와야 합니다: ${jsonencode(local.ca_missing_ep)}"
  }
  expect_failures = [output.platform, check.images_not_verified]
}

run "cluster_autoscaler_version_mismatch_blocks" {
  # 클러스터 1.37인데 이미지 v1.36.x → 막음
  command = plan

  variables {
    eks_pod_enabled    = true
    image_registry     = "harbor.example.internal/iac"
    chart_source       = "local"
    node_autoscaler    = "cluster-autoscaler"
    cluster_autoscaler = { image_tag = "v1.36.2" }
  }

  override_data {
    target = data.aws_ssm_parameter.network_base[0]
    values = { insecure_value = "{\"vpc_id\":\"vpc-0123\",\"name_prefix\":\"hw-iac-dev-an2\",\"enable_public\":true}" }
  }

  assert {
    condition     = local.cluster_minor == "1.37" && local.ca_minor == "1.36" && length(local.ca_missing_ep) == 0
    error_message = "버전 비교: 클러스터 ${coalesce(local.cluster_minor, "null")}, 이미지 ${coalesce(local.ca_minor, "null")}"
  }
  expect_failures = [output.platform, check.images_not_verified]
}

# ── Karpenter (svc 노드만) ─────────────────────────────────
# 04-eks 계약에 svc1 칸 서브넷·클러스터 SG, 05-eks-node 계약에 svc1 노드그룹(EKS 최적화 AMI)이 있는 클러스터
run "karpenter_on" {
  command = plan

  variables {
    eks_pod_enabled = true
    image_registry  = "111111111111.dkr.ecr.ap-northeast-2.amazonaws.com/hw-iac"
    node_autoscaler = "karpenter"
  }

  override_data {
    target = data.aws_ssm_parameter.cluster[0]
    values = { insecure_value = "{\"cluster_name\":\"hw-iac-dev-an2-eks-main-01\",\"name\":\"hw-iac-dev-an2-eks-main-01\",\"version\":\"1.37\",\"endpoint\":\"https://MOCK.gr7.ap-northeast-2.eks.amazonaws.com\",\"certificate_authority\":\"Q0E=\",\"cluster_security_group_id\":\"sg-cluster\",\"slot_subnet_ids\":{\"mgmt\":{\"ap-northeast-2a\":\"subnet-m1\"},\"svc1\":{\"ap-northeast-2a\":\"subnet-s1a\",\"ap-northeast-2c\":\"subnet-s1c\"}}}" }
  }
  override_data {
    target = data.aws_ssm_parameter.nodes[0]
    values = { insecure_value = "{\"cluster_name\":\"hw-iac-dev-an2-eks-main-01\",\"placement\":{\"separated\":true,\"label_key\":\"iac/role\",\"mgmt_selector\":{\"iac/role\":\"mgmt\"},\"svc_selector\":{\"iac/role\":\"svc\"},\"mgmt_tolerations\":[{\"key\":\"CriticalAddonsOnly\",\"operator\":\"Exists\",\"effect\":\"NoSchedule\"}],\"mgmt_taint\":\"CriticalAddonsOnly=true:NoSchedule\"},\"node_groups\":{\"mgmt\":{\"slot\":\"mgmt\",\"sg_id\":\"sg-ngmgmt\",\"ami\":\"AL2023_x86_64_STANDARD\",\"release_version\":\"1.37.0-20261101\"},\"app\":{\"slot\":\"svc1\",\"sg_id\":\"sg-ngapp\",\"ami\":\"AL2023_x86_64_STANDARD\",\"release_version\":\"1.37.0-20261120\"}}}" }
  }
  override_data {
    target = data.aws_ssm_parameter.network_base[0]
    values = { insecure_value = "{\"vpc_id\":\"vpc-0123\",\"name_prefix\":\"hw-iac-dev-an2\",\"enable_public\":false}" }
  }
  override_data {
    target = data.aws_ssm_parameter.network_endpoints[0]
    values = { insecure_value = "{\"interface\":[\"ec2\",\"eks\",\"sts\",\"sqs\",\"ssm\"]}" }
  }
  override_data {
    target = data.aws_ssm_parameter.bootstrap_kms[0]
    values = { insecure_value = "{\"key_arns\":{\"ebs\":\"arn:aws:kms:ap-northeast-2:111111111111:key/ebs\"}}" }
  }
  override_data {
    target = module.image_check[0].data.aws_ecr_repositories.this[0]
    values = { names = ["hw-iac/ecr-public/eks/aws-load-balancer-controller", "hw-iac/charts/aws-load-balancer-controller", "hw-iac/ecr-public/karpenter/controller", "hw-iac/charts/karpenter"] }
  }
  override_data {
    target = module.image_check[0].data.aws_ecr_images.this["hw-iac/ecr-public/karpenter/controller"]
    values = { image_ids = [{ image_tag = "1.15.4", image_digest = "sha256:a" }] }
  }
  override_data {
    target = module.image_check[0].data.aws_ecr_images.this["hw-iac/charts/karpenter"]
    values = { image_ids = [{ image_tag = "1.15.4", image_digest = "sha256:b" }] }
  }

  assert {
    condition     = length(local.platform_errors) == 0 && module.platform[0].platform.node_autoscaler == "karpenter" && module.platform[0].platform.karpenter.node_pool == "svc"
    error_message = "오류 없이 만들어야 합니다: ${jsonencode(local.platform_errors)}"
  }
  assert {
    condition     = jsonencode(local.kp_subnets) == jsonencode(["subnet-s1a", "subnet-s1c"]) && jsonencode(module.platform[0].settings.kp_node_class.subnetSelectorTerms) == jsonencode([{ id = "subnet-s1a" }, { id = "subnet-s1c" }])
    error_message = "노드 서브넷은 04-eks svc1 칸이어야 합니다: ${jsonencode(module.platform[0].settings.kp_node_class.subnetSelectorTerms)}"
  }
  assert {
    condition     = jsonencode(module.platform[0].settings.kp_node_class.securityGroupSelectorTerms) == jsonencode([{ id = "sg-cluster" }, { id = "sg-ngapp" }])
    error_message = "노드 SG는 클러스터 SG + 같은 칸 노드그룹 SG여야 합니다: ${jsonencode(module.platform[0].settings.kp_node_class.securityGroupSelectorTerms)}"
  }
  assert {
    condition     = jsonencode(module.platform[0].settings.kp_node_class.amiSelectorTerms) == jsonencode([{ alias = "al2023@v20261120" }]) && !contains(keys(module.platform[0].settings.kp_node_class), "amiFamily")
    error_message = "AMI는 같은 칸 노드그룹 release_version 날짜의 alias여야 합니다: ${jsonencode(module.platform[0].settings.kp_node_class.amiSelectorTerms)}"
  }
  assert {
    condition     = module.platform[0].settings.kp_node_class.blockDeviceMappings[0].ebs.kmsKeyID == "arn:aws:kms:ap-northeast-2:111111111111:key/ebs" && module.platform[0].settings.kp_node_class.blockDeviceMappings[0].ebs.volumeSize == "50Gi" && module.platform[0].settings.kp_node_class.metadataOptions.httpPutResponseHopLimit == 2
    error_message = "루트 디스크·IMDS: ${jsonencode(module.platform[0].settings.kp_node_class)}"
  }
  assert {
    condition     = module.platform[0].settings.kp_node_pool.template.metadata.labels["iac/role"] == "svc" && !contains(keys(module.platform[0].settings.kp_node_pool.template.spec), "taints") && module.platform[0].settings.kp_node_pool.limits.cpu == "100"
    error_message = "NodePool: ${jsonencode(module.platform[0].settings.kp_node_pool)}"
  }
  assert {
    condition     = jsonencode([for r in module.platform[0].settings.kp_node_pool.template.spec.requirements : r.values if r.key == "kubernetes.io/arch"][0]) == jsonencode(["amd64"])
    error_message = "기본 아키텍처는 같은 칸 노드그룹(x86_64) → amd64여야 합니다."
  }
  assert {
    condition     = module.platform[0].settings.kp_values.settings.isolatedVPC && module.platform[0].settings.kp_values.settings.clusterEndpoint == "https://MOCK.gr7.ap-northeast-2.eks.amazonaws.com" && module.platform[0].settings.kp_values.controller.image.repository == "111111111111.dkr.ecr.ap-northeast-2.amazonaws.com/hw-iac/ecr-public/karpenter/controller" && module.platform[0].settings.kp_values.controller.image.digest == "" && module.platform[0].settings.kp_values.serviceAccount.name == "karpenter" && module.platform[0].settings.kp_values.nodeSelector["iac/role"] == "mgmt"
    error_message = "컨트롤러 값: ${jsonencode(module.platform[0].settings.kp_values)}"
  }
  assert {
    condition     = length(module.platform[0].settings.kp_events) == 5 && jsonencode(module.platform[0].settings.kp_events.spot["detail-type"]) == jsonencode(["EC2 Spot Instance Interruption Warning"])
    error_message = "중단 알림 EventBridge 규칙 5개: ${jsonencode(module.platform[0].settings.kp_events)}"
  }
  assert {
    condition     = module.platform[0].settings.kp_chart.repository == "oci://111111111111.dkr.ecr.ap-northeast-2.amazonaws.com/hw-iac/charts" && module.platform[0].settings.kp_chart.version == "1.15.4" && module.platform[0].settings.ca_values == null
    error_message = "차트: ${jsonencode(module.platform[0].settings.kp_chart)}"
  }
}

# custom AMI 노드그룹 → 그 AMI id + amiFamily AL2023, arm 노드그룹 → arm64, taint·라벨 사용자 값
run "karpenter_custom_ami_from_node_group" {
  command = plan

  variables {
    eks_pod_enabled = true
    image_registry  = "harbor.example.internal/iac"
    chart_source    = "local"
    node_autoscaler = "karpenter"
    karpenter = {
      slot   = "svc2"
      labels = { team = "a", "iac/role" = "x" }
      taints = [{ key = "dedicated", value = "batch", effect = "NoSchedule" }]
    }
  }

  override_data {
    target = data.aws_ssm_parameter.cluster[0]
    values = { insecure_value = "{\"cluster_name\":\"hw-iac-dev-an2-eks-main-01\",\"name\":\"hw-iac-dev-an2-eks-main-01\",\"version\":\"1.37\",\"endpoint\":\"https://MOCK.gr7.ap-northeast-2.eks.amazonaws.com\",\"certificate_authority\":\"Q0E=\",\"cluster_security_group_id\":\"sg-cluster\",\"slot_subnet_ids\":{\"svc2\":{\"ap-northeast-2a\":\"subnet-s2a\"}}}" }
  }
  override_data {
    target = data.aws_ssm_parameter.nodes[0]
    values = { insecure_value = "{\"cluster_name\":\"hw-iac-dev-an2-eks-main-01\",\"placement\":{\"separated\":true,\"label_key\":\"iac/role\",\"mgmt_selector\":{\"iac/role\":\"mgmt\"},\"svc_selector\":{\"iac/role\":\"svc\"},\"mgmt_tolerations\":[],\"mgmt_taint\":null},\"node_groups\":{\"batch\":{\"slot\":\"svc2\",\"sg_id\":\"sg-ngbatch\",\"ami\":\"ami-0abc\",\"release_version\":null},\"arm\":{\"slot\":\"svc2\",\"sg_id\":\"sg-ngarm\",\"ami\":\"AL2023_ARM_64_STANDARD\",\"release_version\":\"1.37.0-20261120\"}}}" }
  }
  override_data {
    target = data.aws_ssm_parameter.network_base[0]
    values = { insecure_value = "{\"vpc_id\":\"vpc-0123\",\"name_prefix\":\"hw-iac-dev-an2\",\"enable_public\":true}" }
  }
  override_data {
    target = data.aws_ssm_parameter.bootstrap_kms[0]
    values = { insecure_value = "{\"key_arns\":{\"ebs\":\"arn:aws:kms:ap-northeast-2:111111111111:key/ebs\"}}" }
  }

  assert {
    condition     = local.kp_ami_id == "ami-0abc" && local.kp_ami_alias == null && local.kp_arm
    error_message = "custom AMI 노드그룹이 있으면 그 AMI: id=${coalesce(local.kp_ami_id, "null")}, alias=${coalesce(local.kp_ami_alias, "null")}"
  }
  assert {
    condition     = jsonencode(local.karpenter_settings.labels) == jsonencode({ "iac/role" = "svc", team = "a" }) && local.karpenter_settings.isolated_vpc == false
    error_message = "라벨은 사용자 값 + iac/role = svc(코드 우선): ${jsonencode(local.karpenter_settings.labels)}"
  }
  # 차트 .tgz가 없어 막힘 (local), 다른 레지스트리라 경고
  expect_failures = [output.platform, check.images_not_verified]
}

run "karpenter_missing_endpoint_and_ami_blocks" {
  command = plan

  variables {
    eks_pod_enabled = true
    image_registry  = "harbor.example.internal/iac"
    chart_source    = "local"
    node_autoscaler = "karpenter"
  }

  # svc1 칸 노드그룹이 없음 → AMI를 정할 수 없음
  override_data {
    target = data.aws_ssm_parameter.cluster[0]
    values = { insecure_value = "{\"cluster_name\":\"hw-iac-dev-an2-eks-main-01\",\"name\":\"hw-iac-dev-an2-eks-main-01\",\"version\":\"1.37\",\"endpoint\":\"https://MOCK.gr7.ap-northeast-2.eks.amazonaws.com\",\"certificate_authority\":\"Q0E=\",\"cluster_security_group_id\":\"sg-cluster\",\"slot_subnet_ids\":{\"svc1\":{\"ap-northeast-2a\":\"subnet-s1a\"}}}" }
  }
  override_data {
    target = data.aws_ssm_parameter.network_base[0]
    values = { insecure_value = "{\"vpc_id\":\"vpc-0123\",\"name_prefix\":\"hw-iac-dev-an2\",\"enable_public\":false}" }
  }
  override_data {
    target = data.aws_ssm_parameter.network_endpoints[0]
    values = { insecure_value = "{\"interface\":[\"ec2\",\"eks\",\"sts\"]}" }
  }
  override_data {
    target = data.aws_ssm_parameter.bootstrap_kms[0]
    values = { insecure_value = "{\"key_arns\":{\"ebs\":\"arn:aws:kms:ap-northeast-2:111111111111:key/ebs\"}}" }
  }

  assert {
    condition     = jsonencode(local.kp_missing_ep) == jsonencode(["sqs", "ssm"]) && local.kp_ami_id == null && local.kp_ami_alias == null
    error_message = "sqs·ssm endpoint와 AMI가 없다고 나와야 합니다: ${jsonencode(local.kp_missing_ep)}"
  }
  assert {
    condition     = length(module.platform) == 0
    error_message = "오류가 있으면 아무것도 만들지 않아야 합니다."
  }
  expect_failures = [output.platform, check.images_not_verified]
}

run "karpenter_requires_separate_mgmt_nodes" {
  command = plan

  variables {
    eks_pod_enabled = true
    image_registry  = "harbor.example.internal/iac"
    chart_source    = "local"
    node_autoscaler = "karpenter"
    karpenter       = { ami_alias = "al2023@v20261120" }
  }

  override_data {
    target = data.aws_ssm_parameter.nodes[0]
    values = { insecure_value = "{\"cluster_name\":\"hw-iac-dev-an2-eks-main-01\",\"placement\":{\"separated\":false,\"label_key\":\"iac/role\",\"mgmt_selector\":{},\"svc_selector\":{},\"mgmt_tolerations\":[],\"mgmt_taint\":null}}" }
  }
  override_data {
    target = data.aws_ssm_parameter.network_base[0]
    values = { insecure_value = "{\"vpc_id\":\"vpc-0123\",\"name_prefix\":\"hw-iac-dev-an2\",\"enable_public\":true}" }
  }
  override_data {
    target = data.aws_ssm_parameter.bootstrap_kms[0]
    values = { insecure_value = "{\"key_arns\":{\"ebs\":\"arn:aws:kms:ap-northeast-2:111111111111:key/ebs\"}}" }
  }

  assert {
    condition     = length([for e in local.platform_errors : e if strcontains(e, "관리 노드(mgmt)가 따로 없습니다")]) == 1
    error_message = "관리 노드가 따로 없으면 막아야 합니다: ${jsonencode(local.platform_errors)}"
  }
  expect_failures = [output.platform, check.images_not_verified]
}

run "reject_karpenter_latest_alias" {
  command = plan

  variables {
    karpenter = { ami_alias = "al2023@latest" }
  }

  expect_failures = [var.karpenter]
}

############################################################
# L7 입구 Istio
############################################################

run "istio_on" {
  # sidecar + istio-cni, gateway(svc) + 앞단 NLB(LB Controller), 메시 STRICT. 같은 계정 ECR에 이미지·차트가 있음
  command = plan

  variables {
    eks_pod_enabled = true
    image_registry  = "111111111111.dkr.ecr.ap-northeast-2.amazonaws.com/hw-iac"
    istio           = { enabled = true, strict_mtls = true }
    common_tags     = { Owner = "iac" }
  }

  override_data {
    target = data.aws_ssm_parameter.nodes[0]
    values = { insecure_value = "{\"cluster_name\":\"hw-iac-dev-an2-eks-main-01\",\"addons\":{\"metrics-server\":{}},\"placement\":{\"separated\":true,\"label_key\":\"iac/role\",\"mgmt_selector\":{\"iac/role\":\"mgmt\"},\"svc_selector\":{\"iac/role\":\"svc\"},\"mgmt_tolerations\":[{\"key\":\"CriticalAddonsOnly\",\"operator\":\"Exists\",\"effect\":\"NoSchedule\"}],\"mgmt_taint\":\"CriticalAddonsOnly=true:NoSchedule\"}}" }
  }
  override_data {
    target = data.aws_ssm_parameter.network_base[0]
    values = { insecure_value = "{\"vpc_id\":\"vpc-0123\",\"name_prefix\":\"hw-iac-dev-an2\",\"enable_public\":false}" }
  }
  override_data {
    target = module.image_check[0].data.aws_ecr_repositories.this[0]
    values = { names = ["hw-iac/ecr-public/eks/aws-load-balancer-controller", "hw-iac/charts/aws-load-balancer-controller", "hw-iac/docker-hub/istio/pilot", "hw-iac/docker-hub/istio/proxyv2", "hw-iac/docker-hub/istio/install-cni", "hw-iac/charts/base", "hw-iac/charts/cni", "hw-iac/charts/istiod", "hw-iac/charts/gateway"] }
  }
  override_data {
    target = module.image_check[0].data.aws_ecr_images.this["hw-iac/ecr-public/eks/aws-load-balancer-controller"]
    values = { image_ids = [{ image_tag = "v3.7.1", image_digest = "sha256:a" }] }
  }
  override_data {
    target = module.image_check[0].data.aws_ecr_images.this["hw-iac/charts/aws-load-balancer-controller"]
    values = { image_ids = [{ image_tag = "3.7.1", image_digest = "sha256:b" }] }
  }
  override_data {
    target = module.image_check[0].data.aws_ecr_images.this["hw-iac/docker-hub/istio/pilot"]
    values = { image_ids = [{ image_tag = "1.32.1", image_digest = "sha256:c" }] }
  }
  override_data {
    target = module.image_check[0].data.aws_ecr_images.this["hw-iac/docker-hub/istio/proxyv2"]
    values = { image_ids = [{ image_tag = "1.32.1", image_digest = "sha256:c" }] }
  }
  override_data {
    target = module.image_check[0].data.aws_ecr_images.this["hw-iac/docker-hub/istio/install-cni"]
    values = { image_ids = [{ image_tag = "1.32.1", image_digest = "sha256:c" }] }
  }
  override_data {
    target = module.image_check[0].data.aws_ecr_images.this["hw-iac/charts/base"]
    values = { image_ids = [{ image_tag = "1.32.1", image_digest = "sha256:c" }] }
  }
  override_data {
    target = module.image_check[0].data.aws_ecr_images.this["hw-iac/charts/cni"]
    values = { image_ids = [{ image_tag = "1.32.1", image_digest = "sha256:c" }] }
  }
  override_data {
    target = module.image_check[0].data.aws_ecr_images.this["hw-iac/charts/istiod"]
    values = { image_ids = [{ image_tag = "1.32.1", image_digest = "sha256:c" }] }
  }
  override_data {
    target = module.image_check[0].data.aws_ecr_images.this["hw-iac/charts/gateway"]
    values = { image_ids = [{ image_tag = "1.32.1", image_digest = "sha256:c" }] }
  }

  assert {
    condition     = length(local.platform_errors) == 0 && length(module.platform) == 1
    error_message = "오류 없이 만들어야 합니다: ${jsonencode(local.platform_errors)}"
  }
  assert {
    condition     = output.images.refs["image:istio_pilot"] == "docker-hub/istio/pilot:1.32.1" && output.images.refs["image:istio_proxy"] == "docker-hub/istio/proxyv2:1.32.1" && output.images.refs["image:istio_cni"] == "docker-hub/istio/install-cni:1.32.1" && output.images.refs["chart:istio_gateway"] == "charts/gateway:1.32.1" && output.images.refs["chart:istiod"] == "charts/istiod:1.32.1"
    error_message = "Istio 이미지·차트 목록: ${jsonencode(output.images.refs)}"
  }
  assert {
    condition     = jsonencode(sort(keys(module.platform[0].settings.istio_charts))) == jsonencode(["base", "cni", "gateway", "istiod"]) && alltrue([for k, c in module.platform[0].settings.istio_charts : c.namespace == "istio-system" && c.version == "1.32.1" && c.repository == "oci://111111111111.dkr.ecr.ap-northeast-2.amazonaws.com/hw-iac/charts"])
    error_message = "Istio 차트: ${jsonencode(module.platform[0].settings.istio_charts)}"
  }
  assert {
    condition     = module.platform[0].settings.istio_values.istiod.global.hub == "111111111111.dkr.ecr.ap-northeast-2.amazonaws.com/hw-iac/docker-hub/istio" && module.platform[0].settings.istio_values.istiod.global.tag == "1.32.1" && module.platform[0].settings.istio_values.istiod.cni.enabled && module.platform[0].settings.istio_values.istiod.nodeSelector["iac/role"] == "mgmt" && module.platform[0].settings.istio_values.istiod.replicaCount == 2
    error_message = "istiod 값 (hub, cni, mgmt 배치): ${jsonencode(module.platform[0].settings.istio_values.istiod)}"
  }
  assert {
    condition     = module.platform[0].settings.istio_values.istiod.meshConfig.ingressClass == "istio" && module.platform[0].settings.istio_values.istiod.meshConfig.ingressSelector == "ingressgateway" && module.platform[0].settings.istio_values.istiod.meshConfig.ingressService == "istio-ingressgateway"
    error_message = "Kubernetes Ingress를 gateway가 받아야 합니다: ${jsonencode(module.platform[0].settings.istio_values.istiod.meshConfig)}"
  }
  assert {
    condition     = module.platform[0].settings.istio_values.gateway.nodeSelector["iac/role"] == "svc" && length(module.platform[0].settings.istio_values.gateway.tolerations) == 0 && module.platform[0].settings.istio_values.gateway.autoscaling.enabled && module.platform[0].settings.istio_values.gateway.autoscaling.minReplicas == 2
    error_message = "gateway는 svc 노드, metrics-server가 있으면 HPA: ${jsonencode(module.platform[0].settings.istio_values.gateway)}"
  }
  assert {
    condition     = module.platform[0].settings.istio_values.gateway.service.annotations["service.beta.kubernetes.io/aws-load-balancer-scheme"] == "internal" && module.platform[0].settings.istio_values.gateway.service.annotations["service.beta.kubernetes.io/aws-load-balancer-nlb-target-type"] == "ip" && module.platform[0].settings.istio_values.gateway.service.annotations["service.beta.kubernetes.io/aws-load-balancer-name"] == "hw-iac-dev-an2-nlb-istio-01" && module.platform[0].settings.istio_values.gateway.service.annotations["service.beta.kubernetes.io/aws-load-balancer-additional-resource-tags"] == "Owner=iac"
    error_message = "앞단 NLB 주석: ${jsonencode(module.platform[0].settings.istio_values.gateway.service.annotations)}"
  }
  assert {
    condition     = module.platform[0].settings.istio_values.mesh.strictMtls && module.platform[0].settings.istio_ingress_class == "istio.io/ingress-controller"
    error_message = "STRICT mTLS 차트와 IngressClass istio가 있어야 합니다."
  }
  assert {
    condition     = module.platform[0].platform.ingress_class == "istio" && module.platform[0].platform.istio.inject_label["istio-injection"] == "enabled" && module.platform[0].platform.istio.gateway.scheme == "internal"
    error_message = "계약: Istio를 고르면 IngressClass는 istio, 주입 라벨·gateway 값이 있어야 합니다: ${jsonencode(module.platform[0].platform)}"
  }
}

run "istio_gateway_internal_only_in_closed_net" {
  # 폐쇄망은 internet-facing 불가, istio-system에 Pod Security 금지 (LB Controller는 필수라 따로 요구하지 않음)
  command = plan

  variables {
    eks_pod_enabled = true
    image_registry  = "registry.example.com/hw-iac"
    chart_source    = "local"
    istio           = { enabled = true, gateway = { scheme = "internet-facing" } }
    pod_security    = { enabled = true, namespaces = ["istio-system"] }
  }

  override_data {
    target = data.aws_ssm_parameter.network_base[0]
    values = { insecure_value = "{\"vpc_id\":\"vpc-0123\",\"name_prefix\":\"hw-iac-dev-an2\",\"enable_public\":false}" }
  }

  assert {
    condition     = length([for e in local.platform_errors : e if strcontains(e, "lb_controller")]) == 0 && length([for e in local.platform_errors : e if strcontains(e, "internet-facing")]) == 1 && length([for e in local.platform_errors : e if strcontains(e, "istio-system")]) == 1 && length(module.platform) == 0
    error_message = "막아야 합니다: ${jsonencode(local.platform_errors)}"
  }
  expect_failures = [output.platform, check.images_not_verified]
}

run "istio_mesh_only_without_gateway" {
  # gateway 없이 메시만: 차트 gateway를 요구하지 않음
  command = plan

  variables {
    eks_pod_enabled = true
    image_registry  = "registry.example.com/hw-iac"
    chart_source    = "local"
    istio           = { enabled = true, gateway = { enabled = false } }
  }

  override_data {
    target = data.aws_ssm_parameter.network_base[0]
    values = { insecure_value = "{\"vpc_id\":\"vpc-0123\",\"name_prefix\":\"hw-iac-dev-an2\"}" }
  }

  assert {
    condition     = length(local.platform_errors) == 1 && strcontains(local.platform_errors[0], "istiod-1.32.1.tgz") && !strcontains(local.platform_errors[0], "gateway-1.32.1.tgz")
    error_message = "gateway가 꺼져 있으면 차트 gateway를 요구하지 않아야 합니다: ${jsonencode(local.platform_errors)}"
  }
  expect_failures = [output.platform, check.images_not_verified]
}

run "reject_istio_bad_version" {
  command = plan

  variables {
    istio = { enabled = true, version = "latest" }
  }

  expect_failures = [var.istio]
}

############################################################
# 운영: Kyverno
############################################################

run "kyverno_on" {
  # 엔진(mgmt 배치) + 기본 정책 3개 Audit. 다른 레지스트리 + local 차트(파일 없음) → 값만 확인하려고 오류 목록을 비교
  command = plan

  variables {
    eks_pod_enabled = true
    image_registry  = "registry.example.com/hw-iac"
    chart_source    = "local"
    kyverno         = { enabled = true, allowed_registries = ["mirror.example.com/base"], exclude_namespaces = ["legacy"] }
  }

  override_data {
    target = data.aws_ssm_parameter.network_base[0]
    values = { insecure_value = "{\"vpc_id\":\"vpc-0123\",\"name_prefix\":\"hw-iac-dev-an2\"}" }
  }

  assert {
    condition     = jsonencode(local.platform_errors) == jsonencode(["차트 파일이 없습니다: ${path.module}/charts/kyverno-3.10.0.tgz, ${path.module}/charts/aws-load-balancer-controller-3.7.1.tgz (chart_source = \"local\")."])
    error_message = "차트 파일 말고는 오류가 없어야 합니다: ${jsonencode(local.platform_errors)}"
  }
  assert {
    condition     = length([for k, p in output.images.refs : p if startswith(p, "ghcr/kyverno/")]) == 7 && output.images.refs["image:kyverno_readiness_checker"] == "ghcr/kyverno/readiness-checker:v1.20.0" && output.images.refs["image:kyverno_kyverno"] == "ghcr/kyverno/kyverno:v1.20.0"
    error_message = "Kyverno 이미지 7개 (ghcr/kyverno/…:v1.20.0): ${jsonencode(output.images.refs)}"
  }
  expect_failures = [output.platform, check.images_not_verified]
}

run "kyverno_values" {
  # 같은 계정 ECR에 이미지·차트가 있음 → 실제 Helm 값 확인 (Enforce)
  command = plan

  variables {
    eks_pod_enabled = true
    image_registry  = "111111111111.dkr.ecr.ap-northeast-2.amazonaws.com/hw-iac"
    kyverno         = { enabled = true, action = "Enforce", policies = ["restrict-registries", "disallow-latest-tag"] }
  }

  override_data {
    target = data.aws_ssm_parameter.network_base[0]
    values = { insecure_value = "{\"vpc_id\":\"vpc-0123\",\"name_prefix\":\"hw-iac-dev-an2\"}" }
  }
  override_data {
    target = module.image_check[0].data.aws_ecr_repositories.this[0]
    values = { names = ["hw-iac/ecr-public/eks/aws-load-balancer-controller", "hw-iac/charts/aws-load-balancer-controller", "hw-iac/ghcr/kyverno/kyverno", "hw-iac/ghcr/kyverno/kyvernopre", "hw-iac/ghcr/kyverno/background-controller", "hw-iac/ghcr/kyverno/cleanup-controller", "hw-iac/ghcr/kyverno/reports-controller", "hw-iac/ghcr/kyverno/kyverno-cli", "hw-iac/ghcr/kyverno/readiness-checker", "hw-iac/charts/kyverno"] }
  }
  override_data {
    target = module.image_check[0].data.aws_ecr_images.this["hw-iac/ghcr/kyverno/kyverno"]
    values = { image_ids = [{ image_tag = "v1.20.0", image_digest = "sha256:a" }] }
  }
  override_data {
    target = module.image_check[0].data.aws_ecr_images.this["hw-iac/ghcr/kyverno/kyvernopre"]
    values = { image_ids = [{ image_tag = "v1.20.0", image_digest = "sha256:a" }] }
  }
  override_data {
    target = module.image_check[0].data.aws_ecr_images.this["hw-iac/ghcr/kyverno/background-controller"]
    values = { image_ids = [{ image_tag = "v1.20.0", image_digest = "sha256:a" }] }
  }
  override_data {
    target = module.image_check[0].data.aws_ecr_images.this["hw-iac/ghcr/kyverno/cleanup-controller"]
    values = { image_ids = [{ image_tag = "v1.20.0", image_digest = "sha256:a" }] }
  }
  override_data {
    target = module.image_check[0].data.aws_ecr_images.this["hw-iac/ghcr/kyverno/reports-controller"]
    values = { image_ids = [{ image_tag = "v1.20.0", image_digest = "sha256:a" }] }
  }
  override_data {
    target = module.image_check[0].data.aws_ecr_images.this["hw-iac/ghcr/kyverno/kyverno-cli"]
    values = { image_ids = [{ image_tag = "v1.20.0", image_digest = "sha256:a" }] }
  }
  override_data {
    target = module.image_check[0].data.aws_ecr_images.this["hw-iac/ghcr/kyverno/readiness-checker"]
    values = { image_ids = [{ image_tag = "v1.20.0", image_digest = "sha256:a" }] }
  }
  override_data {
    target = module.image_check[0].data.aws_ecr_images.this["hw-iac/charts/kyverno"]
    values = { image_ids = [{ image_tag = "3.10.0", image_digest = "sha256:b" }] }
  }

  assert {
    condition     = length(local.platform_errors) == 0 && module.platform[0].platform.kyverno.action == "Enforce"
    error_message = "오류 없이 만들어야 합니다: ${jsonencode(local.platform_errors)}"
  }
  assert {
    condition     = module.platform[0].settings.kyverno_values.global.image.registry == "111111111111.dkr.ecr.ap-northeast-2.amazonaws.com/hw-iac/ghcr" && module.platform[0].settings.kyverno_values.admissionController.replicas == 3 && module.platform[0].settings.kyverno_values.admissionController.nodeSelector["iac/role"] == "mgmt" && module.platform[0].settings.kyverno_values.reportsController.replicas == 2 && module.platform[0].settings.kyverno_values.webhooksCleanup.enabled
    error_message = "Kyverno 값 (이미지 레지스트리, 개수, mgmt 배치): ${jsonencode(module.platform[0].settings.kyverno_values)}"
  }
  assert {
    condition     = module.platform[0].settings.kyverno_values.global.nodeSelector["iac/role"] == "mgmt" && length(module.platform[0].settings.kyverno_values.global.tolerations) > 0
    error_message = "훅 Job도 mgmt 배치(global): ${jsonencode(module.platform[0].settings.kyverno_values)}"
  }
  assert {
    condition     = module.platform[0].settings.kyverno_policy_chart && jsonencode(module.platform[0].settings.kyverno_policy_values.validationActions) == jsonencode(["Deny"]) && module.platform[0].settings.kyverno_policy_values.failurePolicy == "Fail" && module.platform[0].settings.kyverno_policy_values.policies["restrict-registries"] && !module.platform[0].settings.kyverno_policy_values.policies["require-resources"]
    error_message = "정책 값 (Enforce = Deny + Fail, 고른 정책만): ${jsonencode(module.platform[0].settings.kyverno_policy_values)}"
  }
  assert {
    condition     = jsonencode(module.platform[0].settings.kyverno_policy_values.allowedRegistries) == jsonencode(["111111111111.dkr.ecr.ap-northeast-2.amazonaws.com/hw-iac", "111111111111.dkr.ecr.ap-northeast-2.amazonaws.com/svc"]) && contains(module.platform[0].settings.kyverno_policy_values.excludeNamespaces, "kube-system") && contains(module.platform[0].settings.kyverno_policy_values.excludeNamespaces, "kyverno")
    error_message = "허용 레지스트리 = image_registry, 시스템 namespace 제외"
  }
}

run "reject_kyverno_bad_policy" {
  command = plan

  variables {
    kyverno = { enabled = true, policies = ["require-labels"], action = "Deny" }
  }

  expect_failures = [var.kyverno]
}

############################################################
# 운영: KEDA
############################################################

run "keda_on_without_aws" {
  # 기본: AWS 지표 없음 → IAM 역할·endpoint 확인 없음
  command = plan

  variables {
    eks_pod_enabled = true
    image_registry  = "111111111111.dkr.ecr.ap-northeast-2.amazonaws.com/hw-iac"
    keda            = { enabled = true }
  }

  override_data {
    target = data.aws_ssm_parameter.network_base[0]
    values = { insecure_value = "{\"vpc_id\":\"vpc-0123\",\"name_prefix\":\"hw-iac-dev-an2\",\"enable_public\":false}" }
  }
  override_data {
    target = module.image_check[0].data.aws_ecr_repositories.this[0]
    values = { names = ["hw-iac/ecr-public/eks/aws-load-balancer-controller", "hw-iac/charts/aws-load-balancer-controller", "hw-iac/ghcr/kedacore/keda", "hw-iac/ghcr/kedacore/keda-metrics-apiserver", "hw-iac/ghcr/kedacore/keda-admission-webhooks", "hw-iac/charts/keda"] }
  }
  override_data {
    target = module.image_check[0].data.aws_ecr_images.this["hw-iac/ghcr/kedacore/keda"]
    values = { image_ids = [{ image_tag = "2.21.1", image_digest = "sha256:a" }] }
  }
  override_data {
    target = module.image_check[0].data.aws_ecr_images.this["hw-iac/ghcr/kedacore/keda-metrics-apiserver"]
    values = { image_ids = [{ image_tag = "2.21.1", image_digest = "sha256:a" }] }
  }
  override_data {
    target = module.image_check[0].data.aws_ecr_images.this["hw-iac/ghcr/kedacore/keda-admission-webhooks"]
    values = { image_ids = [{ image_tag = "2.21.1", image_digest = "sha256:a" }] }
  }
  override_data {
    target = module.image_check[0].data.aws_ecr_images.this["hw-iac/charts/keda"]
    values = { image_ids = [{ image_tag = "2.21.1", image_digest = "sha256:b" }] }
  }

  assert {
    condition     = length(local.platform_errors) == 0 && length(data.aws_ssm_parameter.network_endpoints) == 0 && !local.kd_aws_on && length(module.platform[0].settings.keda_values.podAnnotations.keda) == 0
    error_message = "AWS 지표가 없으면 역할·endpoint 확인이 없어야 합니다: ${jsonencode(local.platform_errors)}"
  }
  assert {
    condition     = module.platform[0].settings.keda_values.global.image.registry == "111111111111.dkr.ecr.ap-northeast-2.amazonaws.com/hw-iac/ghcr" && module.platform[0].settings.keda_values.nodeSelector["iac/role"] == "mgmt" && module.platform[0].settings.keda_values.operator.replicaCount == 2 && module.platform[0].settings.keda_values.serviceAccount.operator.name == "keda-operator" && module.platform[0].settings.keda_values.clusterName == "hw-iac-dev-an2-eks-main-01"
    error_message = "KEDA 값: ${jsonencode(module.platform[0].settings.keda_values)}"
  }
  assert {
    condition     = output.images.refs["image:keda_metrics_apiserver"] == "ghcr/kedacore/keda-metrics-apiserver:2.21.1" && output.images.refs["chart:keda"] == "charts/keda:2.21.1"
    error_message = "KEDA 이미지·차트: ${jsonencode(output.images.refs)}"
  }
}

run "keda_aws_scalers" {
  # sqs·dynamodb: operator Pod Identity 역할 (이 계정·리전 읽기만). endpoint 있음
  command = plan

  variables {
    eks_pod_enabled = true
    image_registry  = "registry.example.com/hw-iac"
    chart_source    = "local"
    keda            = { enabled = true, aws_scalers = ["sqs", "dynamodb"] }
  }

  override_data {
    target = data.aws_ssm_parameter.network_base[0]
    values = { insecure_value = "{\"vpc_id\":\"vpc-0123\",\"name_prefix\":\"hw-iac-dev-an2\",\"enable_public\":false}" }
  }
  override_data {
    target = data.aws_ssm_parameter.network_endpoints[0]
    values = { insecure_value = "{\"interface\":[\"sqs\"],\"gateway\":{\"s3\":\"vpce-1\",\"dynamodb\":\"vpce-2\"}}" }
  }

  assert {
    condition     = jsonencode(local.platform_errors) == jsonencode(["차트 파일이 없습니다: ${path.module}/charts/keda-2.21.1.tgz, ${path.module}/charts/aws-load-balancer-controller-3.7.1.tgz (chart_source = \"local\")."])
    error_message = "endpoint가 있으면 차트 파일 말고 오류가 없어야 합니다: ${jsonencode(local.platform_errors)}"
  }
  expect_failures = [output.platform, check.images_not_verified]
}

run "keda_aws_policy" {
  # 정책 내용 확인 (local 차트 파일 없음을 피하려고 같은 계정 ECR + 공인망)
  command = plan

  variables {
    eks_pod_enabled = true
    image_registry  = "111111111111.dkr.ecr.ap-northeast-2.amazonaws.com/hw-iac"
    keda            = { enabled = true, aws_scalers = ["sqs", "cloudwatch"] }
  }

  override_data {
    target = data.aws_ssm_parameter.network_base[0]
    values = { insecure_value = "{\"vpc_id\":\"vpc-0123\",\"name_prefix\":\"hw-iac-dev-an2\",\"enable_public\":true}" }
  }
  override_data {
    target = module.image_check[0].data.aws_ecr_repositories.this[0]
    values = { names = ["hw-iac/ecr-public/eks/aws-load-balancer-controller", "hw-iac/charts/aws-load-balancer-controller", "hw-iac/ghcr/kedacore/keda", "hw-iac/ghcr/kedacore/keda-metrics-apiserver", "hw-iac/ghcr/kedacore/keda-admission-webhooks", "hw-iac/charts/keda"] }
  }
  override_data {
    target = module.image_check[0].data.aws_ecr_images.this["hw-iac/ghcr/kedacore/keda"]
    values = { image_ids = [{ image_tag = "2.21.1", image_digest = "sha256:a" }] }
  }
  override_data {
    target = module.image_check[0].data.aws_ecr_images.this["hw-iac/ghcr/kedacore/keda-metrics-apiserver"]
    values = { image_ids = [{ image_tag = "2.21.1", image_digest = "sha256:a" }] }
  }
  override_data {
    target = module.image_check[0].data.aws_ecr_images.this["hw-iac/ghcr/kedacore/keda-admission-webhooks"]
    values = { image_ids = [{ image_tag = "2.21.1", image_digest = "sha256:a" }] }
  }
  override_data {
    target = module.image_check[0].data.aws_ecr_images.this["hw-iac/charts/keda"]
    values = { image_ids = [{ image_tag = "2.21.1", image_digest = "sha256:b" }] }
  }
  override_module {
    target  = module.platform[0].module.keda_pod_identity[0]
    outputs = { id = "a-keda0123", arn = "arn:aws:eks:ap-northeast-2:111111111111:podidentityassociation/hw-iac-dev-an2-eks-main-01/a-keda0123", cluster_name = "hw-iac-dev-an2-eks-main-01" }
  }

  assert {
    # 2026-12-14 실계정: 연결이 생기면 operator를 다시 띄워야 Pod Identity 자격 증명이 들어감 → Pod 주석에 연결 ID
    condition     = module.platform[0].settings.keda_values.podAnnotations.keda["iac/pod-identity-association"] == "a-keda0123"
    error_message = "operator Pod 주석에 연결 ID: ${jsonencode(module.platform[0].settings.keda_values.podAnnotations)}"
  }
  assert {
    condition     = length(local.platform_errors) == 0 && jsonencode([for s in module.platform[0].settings.keda_policy.Statement : s.Sid]) == jsonencode(["CloudWatchMetrics", "SqsQueueLength"])
    error_message = "고른 지표만 정책에: ${jsonencode(module.platform[0].settings.keda_policy)}"
  }
  assert {
    condition     = [for s in module.platform[0].settings.keda_policy.Statement : s.Resource if s.Sid == "SqsQueueLength"][0] == "arn:aws:sqs:ap-northeast-2:111111111111:*"
    error_message = "SQS는 이 계정·리전 큐만"
  }
}

run "keda_closed_net_missing_endpoints_blocks" {
  command = plan

  variables {
    eks_pod_enabled = true
    image_registry  = "registry.example.com/hw-iac"
    chart_source    = "local"
    keda            = { enabled = true, aws_scalers = ["sqs", "cloudwatch", "dynamodb", "kinesis"] }
  }

  override_data {
    target = data.aws_ssm_parameter.network_base[0]
    values = { insecure_value = "{\"vpc_id\":\"vpc-0123\",\"name_prefix\":\"hw-iac-dev-an2\",\"enable_public\":false}" }
  }
  override_data {
    target = data.aws_ssm_parameter.network_endpoints[0]
    values = { insecure_value = "{\"interface\":[\"sqs\"],\"gateway\":{\"s3\":\"vpce-1\"}}" }
  }

  assert {
    condition     = jsonencode(local.kd_missing_ep) == jsonencode(["monitoring", "kinesis-streams", "dynamodb (gateway)"])
    error_message = "없는 endpoint: ${jsonencode(local.kd_missing_ep)}"
  }
  expect_failures = [output.platform, check.images_not_verified]
}

run "reject_keda_bad_scaler" {
  command = plan

  variables {
    keda = { enabled = true, aws_scalers = ["kafka"] }
  }

  expect_failures = [var.keda]
}
