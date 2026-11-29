output "instance_id" {
  value = module.ec2.ec2_instance.id
}

output "private_ip" {
  value = module.ec2.ec2_instance.private_ip
}

output "sg_id" {
  description = "개별 SG ID (다른 stack에서 이 서버로의 접근을 허용할 때 main.tf가 넘겨줌)"
  value       = module.sg.securitygroup_id
}

output "security_group_ids" {
  description = "인스턴스에 붙은 SG (공통 SG, 개별 SG)"
  value       = module.ec2.ec2_instance.vpc_security_group_ids
}

output "role_arn" {
  value = module.role.arn
}

output "sg_rules" {
  description = "적용한 SG 규칙 (기본 규칙 + src/sg_rules.csv)"
  value = {
    ingress = module.sg_ingress.rules
    egress  = module.sg_egress.rules
  }
}

output "agent_log_groups" {
  description = "CloudWatch Agent 설정에 쓸 로그 그룹 이름 (이름 → 로그 그룹)"
  value       = { for k, m in module.agent_log : k => m.name }
}

output "sg_base_rules" {
  description = "코드에 있는 기본 SG 규칙 (<sg>|<방향>|<프로토콜>|<from>|<to>|<대상>). CSV에 같은 규칙을 넣으면 plan에서 막힘"
  value       = local.base_signatures
}

output "cloudwatch_agent" {
  description = "CloudWatch Agent 설정 (SSM 연결 이름 → ID). 비어 있으면 Agent 설정을 하지 않음"
  value       = module.cwagent.association_ids
}

output "data_volumes" {
  description = "데이터 볼륨 (장치 이름 → 볼륨 ID, 마운트 경로)"
  value       = { for k, v in local.data_volumes : k => { volume_id = module.data_volume[k].id, mount_point = v.mount_point } }
}

output "volume_mount" {
  description = "데이터 볼륨 마운트 (SSM 연결 이름 → ID). 비어 있으면 마운트할 볼륨 없음"
  value       = module.volume_mount.association_ids
}

output "sg_ids" {
  description = "이 용도에서 만든 SG (sg_rules.csv의 sg 이름 → ID: app). 03-compute가 다른 용도에 <용도>.<이름>으로 넘김, 04-eks는 eksadm.app을 EKS API 443 출발지로 씀"
  value       = local.sg_ids
}

output "auto_grow" {
  description = "EBS 자동 증설 (알람 이름, 적용 크기: 실제 크기가 tfvars보다 크면 실제 크기)"
  value = {
    alarms           = keys(module.grow_alarm.arns)
    root_volume_size = local.root_volume_size
    data_volume_size = local.data_volume_size
    tag_enabled      = local.grow_any
  }
}

output "key_pair" {
  description = "서버에 지정한 key pair 이름 (지정 안 하면 null)"
  value       = one(data.aws_key_pair.this[*].key_name)
}

output "tools" {
  description = "운영 도구 설치 (SSM 문서·연결 이름, 설치 버전, 버킷 아키텍처)"
  value = {
    document     = one(module.tools_document[*].name)
    associations = module.tools_install.association_ids
    versions     = { for k, t in var.tools : k => t.version }
    arch         = "linux-${local.tool_arch}"
  }
}
