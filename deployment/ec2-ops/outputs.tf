output "errors" {
  description = "만들 수 없는 이유 (비어 있어야 함). 02-shared output ec2_ops precondition이 막음"
  value = compact([
    local.any_enabled && length(var.subnet_ids) == 0 ? "EC2 운영 Lambda를 둘 서브넷이 없습니다 (01-network VPC endpoint 서브넷)." : "",
    var.ebs_auto_grow.enabled && length(local.eg_missing_endpoints) > 0 ? "EBS 자동 증설 Lambda용 VPC endpoint가 없습니다: ${join(", ", local.eg_missing_endpoints)}. 01-network의 interface_endpoints에 추가하세요." : "",
    var.weekend_stop.enabled && !contains(var.network.endpoints.interface, "ec2") ? "주말 중지 Lambda는 VPC 안에서 실행되므로 01-network의 interface_endpoints에 \"ec2\"가 필요합니다." : "",
  ])
}

output "contract" {
  description = "서버 단계(03-compute ec2-common, 04-eks eksadm-common)가 받는 값 (02-shared 계약 shared.ebs_grow·weekend_stop)"
  value = {
    ebs_grow = {
      enabled    = var.ebs_auto_grow.enabled
      lambda_arn = try(module.eg_lambda["this"].arn, null)
      tag_key    = local.eg_tag
      alarm_mark = local.eg_alarm_mark
    }
    weekend_stop = {
      enabled = var.weekend_stop.enabled
      tag_key = local.ws_tag
    }
  }
}

output "status" {
  description = "Lambda·스케줄 상태 (검토용)"
  value = {
    ebs_grow     = try(module.eg_lambda["this"].function_name, null)
    weekend_stop = var.weekend_stop.enabled ? { function_name = module.ws_lambda["this"].function_name, schedules = module.ws_schedule["this"].schedules } : null
  }
}
