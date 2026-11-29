############################################################
# EC2 (2차 조합: 목적 리소스)
############################################################

module "ec2" {
  source = "../../../aws-iac-terraform-module/module/computing/aws-instance-workload"

  name                 = "${local.np}-ec2-${local.purpose}-01-${local.base.az_short[local.instance_az]}"
  root_volume_name     = "${local.np}-vol-${local.purpose}root-01-${local.base.az_short[local.instance_az]}" # 데이터 볼륨(vol-<용도><장치>)과 같은 규칙
  iam_instance_profile = module.instance_profile.name
  key_name             = one(data.aws_key_pair.this[*].key_name)

  ami                    = var.ami
  instance_type          = var.instance_type
  subnet                 = var.common.subnet_ids[local.instance_az]
  vpc_security_group_ids = concat([var.common.common_sg_id, module.sg.securitygroup_id], local.access_sg_ids) # 공통 SG(서버 접근) + 개별 SG(서비스) + 접근자 SG

  volume_size = local.root_volume_size # 이미지 루트 크기 이상. 자동 증설로 늘어난 실제 크기가 더 크면 그 값 (autogrow.tf)
  encrypted   = true
  kms_key_id  = var.kms_key_id
  # 루트 볼륨만 (데이터 볼륨은 volumes.tf)
  # 보호(운영): 서버를 지워도 루트 볼륨은 남김 / 테스트(보호 끔): 서버와 같이 삭제
  root_delete_on_termination = !var.protect_volumes

  user_data = local.user_data # 처음 만들 때만 (SSH 포트 + 용도별 스크립트)

  # IMDS hop limit 1: 서버 안 컨테이너(docker)가 인스턴스 역할(관리자 권한) 자격 증명을 가져가지 못하게 함
  metadata_hop_limit = 1

  common_tags = var.common_tags
  # 리소스 생성 시 태그: 주말 중지 대상 여부, 서비스 그룹(자동 확장 시 Agent 설치 대상·지표 묶음), EBS 자동 증설 허용(루트 볼륨에도 붙음)
  resource_tags = merge(local.resource_tags, {
    WEEKEND_STOP_ENABLE = tostring(var.weekend_stop_enable)
    ServiceGroup        = local.service_group
  }, local.grow_any ? { (local.grow_tag) = "true" } : {}, { for p in var.backup_plans : "Backup-${p}" => "true" })
  site       = local.site
  stack      = var.name
  key_target = local.key
}

# key pair (선택): 담당자가 콘솔에서 만든 key pair를 이름으로 지정 (Terraform은 키를 만들지 않음 → state·Git에 개인 키 없음)
#   이 계정·리전에 없는 이름이면 plan에서 실패
data "aws_key_pair" "this" {
  count    = var.key_pair_name == null ? 0 : 1
  key_name = var.key_pair_name
}
