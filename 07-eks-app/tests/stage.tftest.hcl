# 07-eks-app 단계 루트 검사 (plan만, mock provider). terraform.tfvars 값을 사용합니다.
# 앞 단계가 남긴 Parameter Store 값(04-eks 클러스터, 05-eks-node 노드 계약)은 아래 override_data로 대신합니다.
mock_provider "aws" {
  mock_data "aws_region" {
    defaults = { region = "ap-northeast-2" }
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
    error_message = "기본값(eks_app_enabled = false)에서는 계약을 읽거나 접속하지 않아야 합니다."
  }
  assert {
    condition     = output.cluster == null && output.placement == null
    error_message = "꺼져 있으면 출력이 null이어야 합니다."
  }
}

run "connects_with_contract" {
  command = plan

  variables {
    eks_app_enabled = true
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
    eks_app_enabled   = true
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
    eks_app_enabled = true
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
    eks_app_enabled = true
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
    eks_app_enabled   = true
    eks_exec_role_arn = "role-eks-deployer"
  }

  expect_failures = [output.cluster]
}
