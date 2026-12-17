# 07-eks-app 단계 루트 검사 (plan만, mock provider). terraform.tfvars 값을 사용합니다.
# 앞 단계가 남긴 Parameter Store 값(04-eks 클러스터, 05-eks-node 노드 계약)은 아래 override_data로 대신합니다.
mock_provider "aws" {
  mock_data "aws_region" {
    defaults = { region = "ap-northeast-2" }
  }
  mock_data "aws_caller_identity" {
    defaults = { account_id = "111111111111" }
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

############################################################
# 앱 (apps.tf → deployment/eks-app). 보조 배포: 이미 만들어진 이미지를 바로 올림
############################################################

run "apps_with_ingress" {
  # 06 계약(IngressClass, Pod Security) + 이 계정 ECR svc/에 이미지 있음. 06 레지스트리(중앙 ECR mgmt)는 따라가지 않음
  command = plan

  variables {
    eks_app_enabled = true
    apps = {
      order-api = {
        namespace = "order"
        image     = "app/order/api:1.4.2"
        cpu       = "250m"
        memory    = "512Mi"
        port      = 8080
        ingress   = { host = "order.example.internal" }
        env       = { PROFILE = "dev" }
      }
      order-batch = {
        namespace = "order"
        image     = "app/order/batch:1.0.0"
        replicas  = 1
        cpu       = "100m"
        memory    = "256Mi"
        cpu_limit = "500m"
      }
    }
  }

  override_data {
    target = data.aws_ssm_parameters_by_path.eks_pod[0]
    values = {
      names  = ["/iac/simple/06-eks-pod/platform"]
      values = [jsonencode({ image_registry = "222222222222.dkr.ecr.ap-northeast-2.amazonaws.com/mgmt", ingress_class = "alb", pod_security = { enforce = "baseline", warn = "restricted" } })]
    }
  }
  override_data {
    target = data.aws_ssm_parameter.network_base[0]
    values = { insecure_value = "{\"vpc_id\":\"vpc-0123\",\"name_prefix\":\"hw-iac-dev-an2\",\"enable_public\":false}" }
  }
  override_data {
    target = module.image_check[0].data.aws_ecr_repositories.this[0]
    values = { names = ["svc/app/order/api", "svc/app/order/batch"] }
  }
  override_data {
    target = module.image_check[0].data.aws_ecr_images.this["svc/app/order/api"]
    values = { image_ids = [{ image_tag = "1.4.2", image_digest = "sha256:a" }] }
  }
  override_data {
    target = module.image_check[0].data.aws_ecr_images.this["svc/app/order/batch"]
    values = { image_ids = [{ image_tag = "1.0.0", image_digest = "sha256:b" }] }
  }

  assert {
    condition     = length(local.apps_errors) == 0 && length(module.apps) == 1 && output.images.verified
    error_message = "오류 없이 만들어야 합니다: ${jsonencode(local.apps_errors)}"
  }
  assert {
    condition     = module.apps[0].settings.containers["order-api"].image == "111111111111.dkr.ecr.ap-northeast-2.amazonaws.com/svc/app/order/api:1.4.2"
    error_message = "image_registry가 없으면 06 레지스트리(중앙 ECR)가 아니라 이 계정 ECR svc/ + app 경로여야 합니다."
  }
  assert {
    condition     = jsonencode(module.apps[0].settings.node_selector) == jsonencode({ "iac/role" = "svc" })
    error_message = "관리 노드가 따로 있으면 svc 노드에만 두어야 합니다."
  }
  assert {
    condition     = jsonencode(keys(module.apps[0].settings.namespaces)) == jsonencode(["order"]) && module.apps[0].settings.namespaces.order["pod-security.kubernetes.io/enforce"] == "baseline"
    error_message = "namespace는 한 번만, 06 Pod Security 라벨을 붙여야 합니다: ${jsonencode(module.apps[0].settings.namespaces)}"
  }
  assert {
    condition     = jsonencode([module.apps[0].settings.services, module.apps[0].settings.ingresses, module.apps[0].settings.pdbs]) == jsonencode([["order-api"], ["order-api"], ["order-api"]])
    error_message = "Service·Ingress는 포트 있는 앱, PDB는 replicas 2 이상인 앱만"
  }
  assert {
    condition     = module.apps[0].settings.ingress_annotations["order-api"]["alb.ingress.kubernetes.io/scheme"] == "internal" && module.apps[0].settings.ingress_annotations["order-api"]["alb.ingress.kubernetes.io/target-type"] == "ip"
    error_message = "Ingress 기본은 internal, target-type ip"
  }
  assert {
    condition     = jsonencode(module.apps[0].settings.containers["order-api"].limits) == jsonencode({ memory = "512Mi" }) && module.apps[0].settings.containers["order-batch"].limits.cpu == "500m" && module.apps[0].settings.containers["order-api"].run_as_non_root
    error_message = "limits: memory = requests, cpu는 넣을 때만. 기본 runAsNonRoot"
  }
  assert {
    # 2026-12-14 실계정: 컨테이너 security_context에 빠지면 provider가 false로 채워 Pod 값을 덮음
    condition     = jsonencode(module.apps[0].settings.run_as_non_root["order-api"]) == jsonencode({ pod = true, container = true })
    error_message = "Pod·컨테이너 모두 runAsNonRoot = true: ${jsonencode(module.apps[0].settings.run_as_non_root)}"
  }
}

run "registry_from_variable_without_06" {
  # 06 계약이 없어도(구성요소 안 켬) image_registry를 넣으면 배포. Ingress 없음
  command = plan

  variables {
    eks_app_enabled = true
    image_registry  = "111111111111.dkr.ecr.ap-northeast-2.amazonaws.com/hw-iac"
    apps = {
      web = { namespace = "web", image = "app/web/nginx:1.27.0", replicas = 1, cpu = "100m", memory = "128Mi", port = 8080 }
    }
  }

  override_data {
    target = data.aws_ssm_parameters_by_path.eks_pod[0]
    values = { names = [], values = [] }
  }
  override_data {
    target = module.image_check[0].data.aws_ecr_repositories.this[0]
    values = { names = ["hw-iac/app/web/nginx"] }
  }
  override_data {
    target = module.image_check[0].data.aws_ecr_images.this["hw-iac/app/web/nginx"]
    values = { image_ids = [{ image_tag = "1.27.0", image_digest = "sha256:a" }] }
  }

  assert {
    condition     = length(module.apps) == 1 && length(data.aws_ssm_parameter.network_base) == 0 && length(module.apps[0].settings.pdbs) == 0 && length(module.apps[0].settings.ingresses) == 0
    error_message = "06 계약 없이 배포, Ingress 없으면 01-network를 읽지 않음, replicas 1이면 PDB 없음: ${jsonencode(local.apps_errors)}"
  }
  assert {
    condition     = length(module.apps[0].settings.namespaces.web) == 0
    error_message = "06 Pod Security 값이 없으면 namespace 라벨을 붙이지 않아야 합니다."
  }
}

run "missing_image_blocks" {
  command = plan

  variables {
    eks_app_enabled = true
    image_registry  = "111111111111.dkr.ecr.ap-northeast-2.amazonaws.com/hw-iac"
    apps = {
      web = { namespace = "web", image = "app/web/nginx:1.27.1", cpu = "100m", memory = "128Mi" }
    }
  }

  override_data {
    target = data.aws_ssm_parameters_by_path.eks_pod[0]
    values = { names = [], values = [] }
  }
  override_data {
    target = module.image_check[0].data.aws_ecr_repositories.this[0]
    values = { names = ["hw-iac/app/web/nginx"] }
  }
  override_data {
    target = module.image_check[0].data.aws_ecr_images.this["hw-iac/app/web/nginx"]
    values = { image_ids = [{ image_tag = "1.27.0", image_digest = "sha256:a" }] }
  }

  assert {
    condition     = jsonencode(local.missing_refs) == jsonencode(["hw-iac/app/web/nginx:1.27.1"]) && length(module.apps) == 0
    error_message = "없는 이미지: ${jsonencode(local.missing_refs)}"
  }
  expect_failures = [output.apps]
}

run "central_ecr_other_account_checked" {
  # DevOps 중앙 ECR(다른 계정, 같은 리전): 저장소 목록 없이 저장소마다 이미지를 읽어 확인 (registry_id = 중앙 계정)
  command = plan

  variables {
    eks_app_enabled = true
    image_registry  = "222222222222.dkr.ecr.ap-northeast-2.amazonaws.com/ts-cicd"
    apps = {
      web = { namespace = "web", image = "app/web/nginx:1.27.0", replicas = 1, cpu = "100m", memory = "128Mi", port = 8080 }
    }
  }

  override_data {
    target = data.aws_ssm_parameters_by_path.eks_pod[0]
    values = { names = [], values = [] }
  }
  override_data {
    target = module.image_check[0].data.aws_ecr_images.this["ts-cicd/app/web/nginx"]
    values = { image_ids = [{ image_tag = "1.27.0", image_digest = "sha256:a" }] }
  }

  assert {
    condition     = local.checked && module.image_check[0].cross_ecr && output.images.verified && length(module.apps) == 1
    error_message = "중앙 ECR 확인: checked=${local.checked}, missing=${jsonencode(local.missing_refs)}"
  }
}

run "central_ecr_missing_tag_blocks" {
  command = plan

  variables {
    eks_app_enabled = true
    image_registry  = "222222222222.dkr.ecr.ap-northeast-2.amazonaws.com/ts-cicd"
    apps = {
      web = { namespace = "web", image = "app/web/nginx:1.27.1", cpu = "100m", memory = "128Mi" }
    }
  }

  override_data {
    target = data.aws_ssm_parameters_by_path.eks_pod[0]
    values = { names = [], values = [] }
  }
  override_data {
    target = module.image_check[0].data.aws_ecr_images.this["ts-cicd/app/web/nginx"]
    values = { image_ids = [{ image_tag = "1.27.0", image_digest = "sha256:a" }] }
  }

  assert {
    condition     = jsonencode(local.missing_refs) == jsonencode(["ts-cicd/app/web/nginx:1.27.1"]) && length(module.apps) == 0
    error_message = "중앙 ECR 없는 태그: ${jsonencode(local.missing_refs)}"
  }
  expect_failures = [output.apps]
}

run "default_registry_own_account_svc" {
  # image_registry를 안 넣고 06 계약도 없으면: 이 계정 ECR svc/ (앱은 각 계정, 사용자 결정 2026-12-17)
  command = plan

  variables {
    eks_app_enabled = true
    apps = {
      web = { namespace = "web", image = "app/web/nginx:1.27.0", replicas = 1, cpu = "100m", memory = "128Mi" }
    }
  }

  override_data {
    target = data.aws_ssm_parameters_by_path.eks_pod[0]
    values = { names = [], values = [] }
  }
  override_data {
    target = module.image_check[0].data.aws_ecr_repositories.this[0]
    values = { names = ["svc/app/web/nginx"] }
  }
  override_data {
    target = module.image_check[0].data.aws_ecr_images.this["svc/app/web/nginx"]
    values = { image_ids = [{ image_tag = "1.27.0", image_digest = "sha256:a" }] }
  }

  assert {
    condition     = local.registry == "111111111111.dkr.ecr.ap-northeast-2.amazonaws.com/svc" && module.image_check[0].same_ecr && length(module.apps) == 1
    error_message = "기본 레지스트리는 이 계정 ECR svc/여야 합니다: ${coalesce(local.registry, "null")}, ${jsonencode(local.apps_errors)}"
  }
}

run "app_repository_prefix_changes_default" {
  command = plan

  variables {
    eks_app_enabled       = true
    app_repository_prefix = "shop"
    apps = {
      web = { namespace = "web", image = "app/web/nginx:1.27.1", cpu = "100m", memory = "128Mi" }
    }
  }

  override_data {
    target = data.aws_ssm_parameters_by_path.eks_pod[0]
    values = { names = [], values = [] }
  }
  override_data {
    target = module.image_check[0].data.aws_ecr_repositories.this[0]
    values = { names = [] }
  }

  assert {
    condition     = local.registry == "111111111111.dkr.ecr.ap-northeast-2.amazonaws.com/shop" && jsonencode(local.missing_refs) == jsonencode(["shop/app/web/nginx:1.27.1"]) && length(module.apps) == 0
    error_message = "접두어를 바꾸면 그 저장소에서 확인: ${coalesce(local.registry, "null")}, ${jsonencode(local.missing_refs)}"
  }
  expect_failures = [output.apps]
}

run "ingress_needs_lb_controller_and_internal" {
  # 06에 IngressClass 없음 + 폐쇄망에서 internet-facing + restricted에서 root 실행 → 모두 막음
  command = plan

  variables {
    eks_app_enabled = true
    image_registry  = "harbor.example.internal/iac"
    apps = {
      web = { namespace = "web", image = "app/web/nginx:1.27.0", cpu = "100m", memory = "128Mi", port = 8080, ingress = { scheme = "internet-facing" }, run_as_root = true }
    }
  }

  override_data {
    target = data.aws_ssm_parameters_by_path.eks_pod[0]
    values = {
      names  = ["/iac/simple/06-eks-pod/platform"]
      values = [jsonencode({ image_registry = "harbor.example.internal/iac", ingress_class = null, pod_security = { enforce = "restricted", warn = "restricted" } })]
    }
  }
  override_data {
    target = data.aws_ssm_parameter.network_base[0]
    values = { insecure_value = "{\"enable_public\":false}" }
  }

  assert {
    condition     = length(local.apps_errors) == 3 && length(module.apps) == 0 && !local.checked
    error_message = "IngressClass 없음, internet-facing, root 실행 세 가지를 막아야 합니다: ${jsonencode(local.apps_errors)}"
  }
  expect_failures = [output.apps, check.images_not_verified]
}

run "reject_latest_tag" {
  command = plan

  variables {
    eks_app_enabled = true
    apps = {
      web = { namespace = "web", image = "app/web/nginx:latest", cpu = "100m", memory = "128Mi" }
    }
  }

  expect_failures = [var.apps]
}

run "reject_outside_app_path_and_system_namespace" {
  command = plan

  variables {
    eks_app_enabled = true
    apps = {
      web = { namespace = "kube-system", image = "ecr-public/nginx/nginx:1.27.0", cpu = "100m", memory = "128Mi" }
    }
  }

  expect_failures = [var.apps]
}

run "reject_ingress_without_port" {
  command = plan

  variables {
    eks_app_enabled = true
    apps = {
      web = { namespace = "web", image = "app/web/nginx:1.27.0", cpu = "100m", memory = "128Mi", ingress = {} }
    }
  }

  expect_failures = [var.apps]
}

run "istio_ingress_and_injection" {
  # 06에서 Istio를 고름: Ingress는 IngressClass istio (ALB 주석 없음), namespace에 sidecar 주입 라벨, scheme은 gateway와 같아야 함
  command = plan

  variables {
    eks_app_enabled = true
    image_registry  = "registry.example.com/hw-iac"
    apps = {
      order-api = {
        namespace = "order"
        image     = "app/order/api:1.4.2"
        cpu       = "250m"
        memory    = "512Mi"
        port      = 8080
        ingress   = { host = "order.example.internal" }
      }
      pay-api = {
        namespace = "pay"
        image     = "app/pay/api:2.0.0"
        cpu       = "250m"
        memory    = "512Mi"
        port      = 8080
        ingress   = { host = "pay.example.com", scheme = "internet-facing" }
      }
    }
  }

  override_data {
    target = data.aws_ssm_parameters_by_path.eks_pod[0]
    values = {
      names  = ["/iac/simple/06-eks-pod/platform"]
      values = [jsonencode({ image_registry = "registry.example.com/hw-iac", ingress_class = "istio", pod_security = { enforce = "baseline", warn = "restricted" }, istio = { version = "1.32.1", inject_label = { "istio-injection" = "enabled" }, strict_mtls = false, gateway = { service = "istio-ingressgateway", namespace = "istio-system", scheme = "internal", nlb = "hw-iac-dev-an2-nlb-istio-01" } } })]
    }
  }
  override_data {
    target = data.aws_ssm_parameter.network_base[0]
    values = { insecure_value = "{\"vpc_id\":\"vpc-0123\",\"name_prefix\":\"hw-iac-dev-an2\",\"enable_public\":true}" }
  }

  assert {
    condition     = jsonencode(local.apps_errors) == jsonencode(["06 Istio gateway(앞단 NLB internal)를 지나므로 ingress.scheme이 같아야 합니다: pay-api."]) && length(module.apps) == 0
    error_message = "gateway와 scheme이 다른 앱은 막아야 합니다: ${jsonencode(local.apps_errors)}"
  }
  assert {
    condition     = local.app_namespaces.order["istio-injection"] == "enabled" && local.app_namespaces.pay["pod-security.kubernetes.io/enforce"] == "baseline"
    error_message = "namespace에 주입 라벨과 Pod Security 라벨이 같이 있어야 합니다: ${jsonencode(local.app_namespaces)}"
  }
  expect_failures = [output.apps, check.images_not_verified]
}

run "istio_ingress_class_without_alb_annotations" {
  command = plan

  variables {
    eks_app_enabled = true
    image_registry  = "registry.example.com/hw-iac"
    apps = {
      order-api = {
        namespace = "order"
        image     = "app/order/api:1.4.2"
        cpu       = "250m"
        memory    = "512Mi"
        port      = 8080
        ingress   = { host = "order.example.internal" }
      }
    }
  }

  override_data {
    target = data.aws_ssm_parameters_by_path.eks_pod[0]
    values = {
      names  = ["/iac/simple/06-eks-pod/platform"]
      values = [jsonencode({ image_registry = "registry.example.com/hw-iac", ingress_class = "istio", istio = { version = "1.32.1", inject_label = { "istio-injection" = "enabled" }, strict_mtls = false, gateway = { service = "istio-ingressgateway", namespace = "istio-system", scheme = "internal", nlb = "hw-iac-dev-an2-nlb-istio-01" } } })]
    }
  }
  override_data {
    target = data.aws_ssm_parameter.network_base[0]
    values = { insecure_value = "{\"vpc_id\":\"vpc-0123\",\"name_prefix\":\"hw-iac-dev-an2\",\"enable_public\":false}" }
  }

  assert {
    condition     = length(local.apps_errors) == 0 && length(module.apps[0].settings.ingress_annotations["order-api"]) == 0 && module.apps[0].settings.namespaces.order["istio-injection"] == "enabled"
    error_message = "Istio Ingress에는 ALB 주석이 없어야 하고, namespace에 주입 라벨: ${jsonencode(module.apps[0].settings)}"
  }
  expect_failures = [check.images_not_verified]
}
