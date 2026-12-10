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
    defaults = { user_name = "AWS", password = "token" }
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
    lb_controller    = { enabled = true }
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
    target = data.aws_ecr_repositories.this[0]
    values = { names = ["hw-iac/ecr-public/eks/aws-load-balancer-controller", "hw-iac/charts/aws-load-balancer-controller"] }
  }
  override_data {
    target = data.aws_ecr_images.this["hw-iac/ecr-public/eks/aws-load-balancer-controller"]
    values = { image_ids = [{ image_tag = "v3.7.1", image_digest = "sha256:a" }] }
  }
  override_data {
    target = data.aws_ecr_images.this["hw-iac/charts/aws-load-balancer-controller"]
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
}

run "missing_image_blocks" {
  # 이미지 태그가 저장소에 없으면 만들지 않고 막음
  command = plan

  variables {
    eks_pod_enabled = true
    image_registry  = "111111111111.dkr.ecr.ap-northeast-2.amazonaws.com/hw-iac"
    lb_controller   = { enabled = true }
  }

  override_data {
    target = data.aws_ssm_parameter.network_base[0]
    values = { insecure_value = "{\"vpc_id\":\"vpc-0123\",\"name_prefix\":\"hw-iac-dev-an2\"}" }
  }
  override_data {
    target = data.aws_ecr_repositories.this[0]
    values = { names = ["hw-iac/ecr-public/eks/aws-load-balancer-controller"] }
  }
  override_data {
    target = data.aws_ecr_images.this["hw-iac/ecr-public/eks/aws-load-balancer-controller"]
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
    lb_controller   = { enabled = true }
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
    lb_controller   = { enabled = true }
  }

  override_data {
    target = data.aws_ssm_parameter.network_base[0]
    values = { insecure_value = "{\"vpc_id\":\"vpc-0123\",\"name_prefix\":\"hw-iac-dev-an2\"}" }
  }

  assert {
    condition     = !local.same_ecr && length(data.aws_ecr_repositories.this) == 0 && output.images.charts.lbc == "./charts/aws-load-balancer-controller-3.7.1.tgz"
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
    target = data.aws_ecr_repositories.this[0]
    values = { names = ["hw-iac/k8s/autoscaling/cluster-autoscaler", "hw-iac/charts/cluster-autoscaler"] }
  }
  override_data {
    target = data.aws_ecr_images.this["hw-iac/k8s/autoscaling/cluster-autoscaler"]
    values = { image_ids = [{ image_tag = "v1.37.0", image_digest = "sha256:a" }] }
  }
  override_data {
    target = data.aws_ecr_images.this["hw-iac/charts/cluster-autoscaler"]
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
    condition     = module.platform[0].settings.ca_chart.repository == "oci://111111111111.dkr.ecr.ap-northeast-2.amazonaws.com/hw-iac/charts" && module.platform[0].settings.ca_chart.version == "9.61.0" && module.platform[0].settings.lbc_values == null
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

run "karpenter_not_yet" {
  command = plan

  variables {
    eks_pod_enabled = true
    image_registry  = "111111111111.dkr.ecr.ap-northeast-2.amazonaws.com/hw-iac"
    node_autoscaler = "karpenter"
  }

  override_data {
    target = data.aws_ssm_parameter.network_base[0]
    values = { insecure_value = "{\"vpc_id\":\"vpc-0123\",\"name_prefix\":\"hw-iac-dev-an2\"}" }
  }

  expect_failures = [output.platform]
}
