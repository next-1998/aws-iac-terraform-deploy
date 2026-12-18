# ec2-<용도> stack들이 받는 표준 입력 묶음
output "contract" {
  description = "ec2-common → ec2-<용도> 표준 연결 값"

  # EC2는 CloudWatch Agent(지표·로그)가 필수입니다. 워크로드는 private 기본이라 logs, monitoring endpoint가 있어야 전송됩니다 (public 사용 여부와 무관).
  precondition {
    condition     = length(local.missing_azs) == 0
    error_message = "EC2 서브넷이 없는 AZ가 있습니다 (${join(", ", local.missing_azs)}): 태그 Use-ec2 = true (Tier = private) 서브넷이 없고, VPC에 내부 대역(01-network vpc_cidrs의 100.64.0.0/16 internal)도 없습니다. 01-network에서 Use-ec2 태그 서브넷(purpose_subnets)을 만들거나 내부 대역을 추가하세요."
  }
  precondition {
    condition     = length(setsubtract(["logs", "monitoring"], var.network.endpoints.interface)) == 0
    error_message = "EC2 CloudWatch Agent용 VPC endpoint가 없습니다: ${join(", ", setsubtract(["logs", "monitoring"], var.network.endpoints.interface))}. 01-network의 interface_endpoints에 추가하세요."
  }
  value = {
    # 01-network contract (VPC, edge/public 서브넷, DNS, prefix list 등)
    network = var.network

    # EC2 공통 네트워크
    subnet_ids     = local.ec2_subnet_ids                                                          # AZ → ID (태그 Use-ec2 서브넷 또는 자기 서브넷)
    manual_subnets = { for k, s in local.manual_subnets : k => module.subnet[k].vpc_subnet[0].id } # 수동 (이름 → ID)
    subnet_cidrs   = { for k, s in local.all_subnets : k => s.cidr }
    # SSH 포트와 처음 만들 때 실행할 설정 스크립트 (ec2-<용도>가 user_data 앞에 붙임)
    ssh_port = var.ssh_port
    # 접근자 목록 (01-network access_lists). 운영 모드면 operation = false 목록(수행사)은 뺌. project_access면 수행사 목록 SSH를 공통 SG에
    access_lists = local.access_lists
    # 22(기본)면 스크립트를 넣지 않음 (기존 서버·자동 확장 launch template이 바뀌지 않게). 바꾸면 자동 확장 서버는 순차 교체, 고정 서버는 그대로
    ssh_user_data   = var.ssh_port == 22 ? null : templatefile("${path.module}/src/ssh_port.sh", { ssh_port = var.ssh_port })
    route_table_ids = { for az in local.rt_azs : az => module.rt[az].vpc_rt.id } # 자기 서브넷의 라우트 테이블 (태그 서브넷이면 01-network 관리)

    # 공통 SG (서버 접근용)
    common_sg_id = module.common_sg.securitygroup_id
    # 용도별 SG (<용도>.<app|acc|alb> → ID). ec2-app이 규칙을 붙이고 서버·ALB에 연결
    purpose_sg_ids = { for k, m in module.purpose_sg : k => m.securitygroup_id }
    project_access = var.project_access

    # 로그 그룹 암호화 CMK (00-bootstrap의 logs 키). ec2-<용도>가 Agent 로그 그룹에 씀
    logs_kms_key_arn = var.logs_kms_key_arn

    # EBS 자동 증설 (02-shared ec2-ops Lambda, 켜지 않으면 lambda_arn = null). ec2-<용도>가 알람 이름·태그에 씀
    ebs_grow = var.ebs_grow
  }
}

output "subnet_cidrs" {
  value = { for k, s in local.all_subnets : k => s.cidr }
}

output "route_table_ids" {
  value = { for az in local.rt_azs : az => module.rt[az].vpc_rt.id }
}

output "common_sg_id" {
  value = module.common_sg.securitygroup_id
}

output "sg_rules" {
  description = "CSV에서 읽어 적용한 SG 규칙 (src/sg_rules.csv)"
  value = {
    ingress = module.sg_ingress.rules
    egress  = module.sg_egress.rules
  }
}

output "purpose_sg_names" {
  description = "용도별 SG 이름 (<용도>.<app|acc|alb> → 이름)"
  value       = { for k, s in local.purpose_sg_list : k => "${local.np}-sg-${s.purpose}${s.sg == "app" ? "" : s.sg}-01" }
}
