# VPC 밖(GitLab Runner·사내망)에서 닿아야 하는 것 (2026-12-15): EKS 컨트롤 플레인(Use-ekscp)·Resolver inbound(Use-rslvin)
# network-base 단독 실행 (mock provider). 실행: terraform -chdir=tests test -filter=network_outside.tftest.hcl

mock_provider "aws" {
  mock_data "aws_availability_zones" {
    defaults = { names = ["ap-northeast-2a", "ap-northeast-2b", "ap-northeast-2c", "ap-northeast-2d"] }
  }
}

variables {
  site             = "simple"
  vpc_name         = "simple-vpc"
  name_prefix      = "hw-iac-dev-an2"
  enable_flow_logs = false
  vpc_cidrs        = [{ cidr = "10.227.0.0/23", role = "routable" }, { cidr = "100.64.0.0/16", role = "internal" }]
}

run "reject_ekscp_in_internal_range" {
  # 컨트롤 플레인·Resolver는 VPC 밖에서 닿아야 함 → 내부 대역(100.64) 서브넷은 막음
  command = plan
  module { source = "../deployment/network-base" }
  variables {
    purpose_subnets = {
      ekscp = { cidrs = { a = "100.64.250.0/28", b = "100.64.250.16/28" }, use = ["ekscp"] }
    }
  }
  expect_failures = [output.input_checks]
}

run "reject_resolver_inbound_without_allowed" {
  # 조회를 허용할 대역(allowed_cidrs, corp_cidrs, peering)이 없으면 막음
  command = plan
  module { source = "../deployment/network-base" }
  variables {
    resolver_inbound = { enabled = true }
  }
  expect_failures = [output.input_checks]
}

run "reject_resolver_inbound_single_az" {
  command = plan
  module { source = "../deployment/network-base" }
  variables {
    az_count         = 1
    corp_cidrs       = ["10.100.0.0/16"]
    resolver_inbound = { enabled = true }
  }
  expect_failures = [output.input_checks]
}

run "ekscp_routable_ok" {
  # routable 예비 .112/28에 컨트롤 플레인·Resolver 전용 서브넷 → 검사 통과, inbound는 그 서브넷
  command = plan
  module { source = "../deployment/network-base" }
  variables {
    corp_cidrs       = ["10.100.0.0/16"]
    resolver_inbound = { enabled = true }
    purpose_subnets = {
      ekscp = { cidrs = { a = "10.227.0.112/28", b = "10.227.1.112/28" }, use = ["ekscp", "rslvin"] }
    }
  }
  assert {
    condition     = output.input_checks == "ok" && output.resolver_inbound.subnet_source == "rslvin"
    error_message = "inbound: ${jsonencode(output.resolver_inbound)}"
  }
}
