# 01-network 단계 루트 검사 (plan만, mock provider). terraform.tfvars 값을 사용합니다.
mock_provider "aws" {
  mock_data "aws_availability_zones" {
    defaults = { names = ["ap-northeast-2a", "ap-northeast-2b", "ap-northeast-2c", "ap-northeast-2d"] }
  }
  mock_data "aws_ssm_parameter" {
    defaults = { insecure_value = "{\"bucket\":\"iac-logs-111111111111-ap-northeast-2\",\"bucket_arn\":\"arn:aws:s3:::iac-logs-111111111111-ap-northeast-2\"}" }
  }
}

override_data {
  target = data.aws_ssm_parameter.bootstrap_naming
  values = { insecure_value = "{\"prefix\":\"hw-iac-dev-an2\",\"vpc_name\":\"hw-iac-dev-an2-vpc-simple-01\"}" }
}

run "writes_contract_bundles" {
  command = plan
  assert {
    condition     = toset(keys(module.contract.names)) == toset(["base", "subnets", "routing", "endpoints", "dns"])
    error_message = "묶음: ${jsonencode(keys(module.contract.names))}"
  }
  assert {
    condition     = module.contract.names["base"] == "/iac/simple/01-network/base" && module.contract.tiers["base"] == "Intelligent-Tiering"
    error_message = "경로: ${module.contract.names["base"]}"
  }
}

run "uses_bootstrap_log_bucket_by_default" {
  command = plan
  assert {
    condition     = local.log_bucket_arn == "arn:aws:s3:::iac-logs-111111111111-ap-northeast-2"
    error_message = "log bucket: ${local.log_bucket_arn}"
  }
}

run "uses_central_log_bucket_when_set" {
  command = plan
  variables {
    central_log_bucket_arn = "arn:aws:s3:::central-logs"
  }
  assert {
    condition     = local.log_bucket_arn == "arn:aws:s3:::central-logs" && length(data.aws_ssm_parameter.bootstrap_logs) == 0
    error_message = "central log bucket not used: ${local.log_bucket_arn}"
  }
}

run "names_follow_central_prefix" {
  # 이름: <접두어>-<유형>-<이름>-<순번>[-<AZ>] (접두어는 00-bootstrap naming)
  command = plan
  assert {
    condition     = module.network_base.contract.base.vpc_name == "hw-iac-dev-an2-vpc-simple-01" && module.network_base.contract.base.name_prefix == "hw-iac-dev-an2"
    error_message = "VPC 이름: ${module.network_base.contract.base.vpc_name}"
  }
}

run "access_lists_created_empty" {
  # 접근자 목록(admin, developer, project_adm, project_dev)은 항상 만들고 처음에는 항목 0개. contract에 id·operation을 남김
  command = plan
  variables {
    prefix_lists = {}
  }
  assert {
    condition = (
      toset(keys(module.network_base.contract.routing.access_lists)) == toset(["admin", "developer", "project_adm", "project_dev"]) &&
      module.network_base.contract.routing.access_lists["project_adm"].operation == false && module.network_base.contract.routing.access_lists["project_dev"].operation == false &&
      module.network_base.contract.routing.access_lists["admin"].operation == true &&
      length(module.network_base.prefix_list_entries["developer"]) == 0
    )
    error_message = "접근자 목록: ${jsonencode(module.network_base.prefix_list_entries)}"
  }
}

run "access_list_entries_from_tfvars" {
  # 같은 이름을 prefix_lists에 넣으면 그 항목이 들어감 (max_entries는 access_lists 값)
  command = plan
  variables {
    prefix_lists = { admin = { max_entries = 3, entries = { "10.185.66.0/24" = "admin-pc" } } }
  }
  assert {
    condition     = jsonencode(module.network_base.prefix_list_entries["admin"]) == jsonencode({ "10.185.66.0/24" = "admin-pc" }) && module.network_base.contract.routing.prefix_list_max_entries["admin"] == 5
    error_message = "접근자 목록 항목: ${jsonencode(module.network_base.prefix_list_entries)}"
  }
}

# 폐쇄망(기본): public 상위 존이 계정에 없어도 됨 → 01-network는 상위 존을 찾지 않음
run "closed_network_needs_no_parent_zone" {
  command = plan
  assert {
    condition     = var.enable_public == false && var.root_domain != "" && module.network_base.contract.dns.parent_zone_id == null && module.network_base.contract.dns.zone_name != null
    error_message = "dns: ${jsonencode(module.network_base.contract.dns)}"
  }
}

run "public_zone_uses_parent_zone" {
  command = plan
  variables {
    enable_public = true
  }
  override_data {
    target = module.network_base.data.aws_route53_zone.parent[0]
    values = { zone_id = "ZPARENT0000000" }
  }
  assert {
    condition     = module.network_base.contract.dns.parent_zone_id == "ZPARENT0000000"
    error_message = "parent: ${jsonencode(module.network_base.contract.dns.parent_zone_id)}"
  }
}

# ── VPC 밖(GitLab Runner·사내망)에서 EKS API·비공개 존 조회 (2026-12-15) ──
run "resolver_inbound_off_by_default" {
  command = plan
  assert {
    condition     = module.network_base.resolver_inbound.enabled == false && module.network_base.contract.dns.resolver_inbound_ips == []
    error_message = "기본은 꺼짐: ${jsonencode(module.network_base.resolver_inbound)}"
  }
}

run "resolver_inbound_in_transit_by_default" {
  # Use-rslvin 서브넷이 없으면 transit 서브넷, 허용 대역은 corp_cidrs (tcp·udp 53)
  command = plan
  variables {
    corp_cidrs       = ["10.100.0.0/16"]
    resolver_inbound = { enabled = true }
  }
  assert {
    condition     = module.network_base.resolver_inbound.enabled && module.network_base.resolver_inbound.subnet_source == "transit" && jsonencode(module.network_base.resolver_inbound.allowed_cidrs) == jsonencode(["10.100.0.0/16"])
    error_message = "inbound: ${jsonencode(module.network_base.resolver_inbound)}"
  }
  assert {
    condition     = jsonencode(module.network_base.resolver_inbound.sg_rules) == jsonencode(["tcp|10.100.0.0/16", "udp|10.100.0.0/16"])
    error_message = "SG: ${jsonencode(module.network_base.resolver_inbound.sg_rules)}"
  }
}

run "resolver_inbound_and_ekscp_by_tag" {
  # routable 리소스는 태그로 고름: 예비 .112/28에 컨트롤 플레인·Resolver 전용 서브넷 (태그 Use-ekscp, Use-rslvin)
  command = plan
  variables {
    corp_cidrs       = ["10.100.0.0/16"]
    resolver_inbound = { enabled = true, allowed_cidrs = ["10.50.0.0/24"] }
    purpose_subnets = {
      ekscp = { cidrs = { a = "10.227.0.112/28", b = "10.227.1.112/28" }, use = ["ekscp", "rslvin"] }
    }
  }
  assert {
    condition     = module.network_base.resolver_inbound.subnet_source == "rslvin" && jsonencode(module.network_base.resolver_inbound.allowed_cidrs) == jsonencode(["10.50.0.0/24"])
    error_message = "inbound: ${jsonencode(module.network_base.resolver_inbound)}"
  }
  assert {
    condition     = toset(keys(module.network_base.contract.subnets.purpose_cidrs_for)) == toset(["ekscp", "rslvin"]) && jsonencode(module.network_base.contract.subnets.purpose.ekscp.use) == jsonencode(["ekscp", "rslvin"])
    error_message = "용도 지정: ${jsonencode(module.network_base.contract.subnets.purpose_cidrs_for)}"
  }
}

run "purpose_subnet_for_ec2_purpose" {
  # EC2 용도별 서브넷: use = ["ec2-<용도>"] → 태그 Use-ec2-<용도> (03-compute가 그 용도 서버를 둠), NAT·S3 경로도 붙음
  command = plan
  variables {
    purpose_subnets = {
      web = { cidrs = { a = "10.227.0.112/28", b = "10.227.1.112/28" }, use = ["ec2-frontend"] }
    }
  }
  assert {
    condition     = toset(keys(module.network_base.contract.subnets.purpose_cidrs_for)) == toset(["ec2-frontend"])
    error_message = "용도 지정: ${jsonencode(module.network_base.contract.subnets.purpose_cidrs_for)}"
  }
}
