output "errors" {
  description = "만들 수 없는 이유 (비어 있어야 함). 04-eks가 ec2-eksadm을 만들지 않고 output eksadm precondition으로 막음"
  value = compact([
    local.subnet_use == null ? "EKS 관리 서버(eksadm)를 둘 서브넷이 없습니다: 태그 Use-eksadm = true 또는 Use-ec2 = true (Tier = private) 서브넷이 AZ마다 있어야 합니다 (routable). 01-network purpose_subnets의 use에 \"eksadm\"(또는 \"ec2\")을 넣어 apply하거나, 04-eks eksadm.enabled = false로 끄세요." : "",
    length(setsubtract(["logs", "monitoring"], var.network.endpoints.interface)) > 0 ? "EKS 관리 서버 CloudWatch Agent용 VPC endpoint가 없습니다: ${join(", ", setsubtract(["logs", "monitoring"], var.network.endpoints.interface))}. 01-network의 interface_endpoints에 추가하세요." : "",
  ])
}

output "contract" {
  description = "ec2-eksadm common 입력 (ec2-common contract와 같은 모양. EBS 자동 증설은 서비스용 EC2만 대상이라 끔)"
  value = {
    network          = var.network
    subnet_ids       = local.subnet_ids
    subnet_use       = local.subnet_use
    ssh_port         = var.ssh_port
    access_lists     = { for n, a in try(local.routing.access_lists, {}) : n => { id = a.id, max_entries = a.max_entries, project = !a.operation } if a.operation || !var.operation }
    ssh_user_data    = var.ssh_port == 22 ? null : templatefile("${path.module}/../ec2-common/src/ssh_port.sh", { ssh_port = var.ssh_port })
    common_sg_id     = module.common_sg.securitygroup_id
    logs_kms_key_arn = var.logs_kms_key_arn
    ebs_grow         = { enabled = false, lambda_arn = null, tag_key = "EBS_AUTO_GROW", alarm_mark = "-ebsgrow-" }
  }
}
