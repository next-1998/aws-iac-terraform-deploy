############################################################
# 데이터 볼륨 (volumes 한 줄 = 디스크 하나, 고정 서버에만)
#   키 "<server_no>-<no>": device_name을 바꾸면 볼륨이 다시 만들어짐. 크기는 늘리기만 (서버 교체 없음)
#   AZ는 서버를 따름. 서버를 다시 만들어도 볼륨은 남아 다시 붙음
############################################################
locals {
  data_volumes = {
    for k, v in var.volumes : k => merge(v, {
      server   = local.servers[v.server_no]
      dev      = basename(v.device_name)
      vol_key  = "${local.servers[v.server_no].key}_data_${lower(replace(basename(v.device_name), "/[^a-zA-Z0-9]/", "_"))}"
      mount_pt = v.mount_point == null ? null : trimsuffix(v.mount_point, "/")
    })
  }
}

module "data_volume" {
  source   = "../../../aws-iac-terraform-module/module/computing/aws-ebs-workload/volume"
  for_each = local.data_volumes

  name              = "${local.np}-vol-${local.p}${each.value.dev}-${each.value.server.nn}-${each.value.server.az_s}"
  availability_zone = each.value.server.az_name
  volume_size       = local.data_volume_size[each.key] # 자동 증설 볼륨은 실제 크기가 더 크면 그 값 (autogrow.tf)
  volume_type       = each.value.volume_type
  encrypted         = true
  kms_key_id        = var.kms_key_id
  prevent_destroy   = var.protect_volumes # 보호(운영)면 terraform destroy로 지울 수 없음

  common_tags   = var.common_tags
  resource_tags = merge(local.resource_tags, each.value.auto_grow != null ? { (local.grow_tag) = "true" } : {})
  site          = local.site
  stack         = local.name
  key_target    = each.value.vol_key
}

module "data_volume_attachment" {
  source   = "../../../aws-iac-terraform-module/module/computing/aws-ebs-workload/attachment"
  for_each = local.data_volumes

  device_name = each.value.device_name
  volume_id   = module.data_volume[each.key].id
  instance_id = module.ec2[each.value.server_no].ec2_instance.id
}

############################################################
# 데이터 볼륨 마운트 (서버마다 SSM 연결로 src/mount_volumes.sh 실행, mount_point가 있는 볼륨만)
#   볼륨 연결 결과를 값으로 참조하므로 붙은 뒤에 실행됨. 볼륨을 추가하거나 크기를 바꾸면 다시 실행
############################################################
locals {
  # 서버 → <볼륨 ID>|<장치 이름>|<마운트 경로>|<파일시스템>|<fstab 옵션>|<크기>
  mount_lines = {
    for sk in distinct([for k, v in local.data_volumes : v.server_no if v.mount_pt != null]) : sk => [
      for k, v in local.data_volumes :
      join("|", [module.data_volume_attachment[k].attachment.volume_id, v.device_name, v.mount_pt, v.fs_type, v.mount_options, tostring(local.data_volume_size[k])])
      if v.server_no == sk && v.mount_pt != null
    ]
  }
}

module "volume_mount" {
  source = "../../../aws-iac-terraform-module/module/management/aws-ssm-association-workload"

  associations = {
    for sk, lines in local.mount_lines : "${local.np}-ssa-${local.p}mount-${local.servers[sk].nn}" => {
      instance_ids = [module.ec2[sk].ec2_instance.id]
      parameters = {
        commands = join("\n", [
          "VOLUMES='${join("\n", lines)}'",
          file("${path.module}/src/mount_volumes.sh"),
        ])
      }
      # 최초 이미지를 이 서버로 만들 때는 마운트가 끝난 뒤 찍히도록 성공까지 대기
      wait_for_success_seconds = local.make_image && sk == local.image_server ? 1800 : null
    }
  }
}

############################################################
# EBS 자동 증설 (servers root_auto_grow_max, volumes auto_grow_max)
#   Agent 디스크 사용률 → 알람(> threshold) → 02-shared 증설 Lambda (deployment/ec2-ops) → 볼륨·파일시스템 확장
#   켠 볼륨·서버는 태그 EBS_AUTO_GROW = "true" (Lambda IAM 조건)
#   자동으로 늘어난 볼륨은 입력보다 큼 → 실제 크기를 읽어 큰 값을 씀 (줄이려다 실패하지 않게)
############################################################
locals {
  grow_tag  = var.common.ebs_grow.tag_key
  grow_data = { for k, v in local.data_volumes : k => v if v.auto_grow != null }
  # 서버마다 증설 대상이 있는지 (서버 태그)
  grow_server = { for k, s in local.servers : k => s.root_auto_grow != null || anytrue([for v in values(local.grow_data) : v.server_no == k]) }
  grow_any    = anytrue(values(local.grow_server))

  grow_lookup_keys = concat(
    [for k, s in local.servers : "${s.key}_vol" if s.root_auto_grow != null],
    [for k, v in local.grow_data : "${v.vol_key}_vol"],
  )
}

# 실제 크기 (처음 배포 때는 볼륨이 없어 빈 결과)
data "aws_ebs_volumes" "grow" {
  count = local.grow_any ? 1 : 0

  filter {
    name   = "tag:Stack"
    values = ["${local.site}/${local.name}"]
  }
  filter {
    name   = "tag:ResourceKey"
    values = local.grow_lookup_keys
  }
  filter {
    # 서버를 다시 만들 때 남은 이전 루트 볼륨(available)은 제외
    name   = "status"
    values = ["in-use"]
  }
}

data "aws_ebs_volume" "grow" {
  for_each = toset(try(data.aws_ebs_volumes.grow[0].ids, []))

  filter {
    name   = "volume-id"
    values = [each.key]
  }
}

locals {
  # ResourceKey → 실제 크기 (같은 키가 여럿이면 가장 큰 값)
  grow_actual = { for k in distinct([for v in data.aws_ebs_volume.grow : v.tags["ResourceKey"]]) : k => max([for v in data.aws_ebs_volume.grow : v.size if v.tags["ResourceKey"] == k]...) }

  root_volume_size = {
    for k, s in local.servers : k => s.root_auto_grow == null ? s.root_volume_size : max(s.root_volume_size, lookup(local.grow_actual, "${s.key}_vol", 0))
  }
  data_volume_size = {
    for k, v in local.data_volumes : k => v.auto_grow == null ? v.volume_size : max(v.volume_size, lookup(local.grow_actual, "${v.vol_key}_vol", 0))
  }

  # 증설 대상 (알람 키 <NN><root|장치> → 서버, 볼륨, 경로, 상한)
  grow_targets = merge(
    { for k, s in local.servers : "${s.nn}-root" => { server = k, volume_id = module.ec2[k].root_volume_id, path = "/", max = s.root_auto_grow } if s.root_auto_grow != null },
    { for k, v in local.grow_data : "${v.server.nn}-${v.dev}" => { server = v.server_no, volume_id = module.data_volume[k].id, path = v.mount_pt, max = v.auto_grow } },
  )
}

module "grow_alarm" {
  source = "../../../aws-iac-terraform-module/module/monitor_log/aws-cloudwatch-workload/metric-alarm"

  name = "${local.np}-alm-${local.p}-ebsgrow"
  alarms = {
    for k, t in local.grow_targets : "${local.np}-alm-${local.p}${var.common.ebs_grow.alarm_mark}${k}-01" => {
      # Lambda가 읽는 대상 정보 (key=value)
      description         = "EBS auto grow volume=${t.volume_id} instance=${module.ec2[t.server].ec2_instance.id} path=${t.path} max=${t.max} percent=${var.auto_grow.increase_percent} min=${var.auto_grow.min_increase}"
      expression          = "SELECT MAX(disk_used_percent) FROM CWAgent WHERE InstanceId = '${module.ec2[t.server].ec2_instance.id}' AND path = '${t.path}'"
      label               = "disk_used_percent ${t.path}"
      comparison_operator = "GreaterThanThreshold"
      threshold           = var.auto_grow.threshold
      period              = 300
      evaluation_periods  = 1
      treat_missing_data  = "notBreaching"
      alarm_actions       = compact([var.common.ebs_grow.lambda_arn])
    }
  }

  common_tags   = var.common_tags
  resource_tags = local.resource_tags
  site          = local.site
  stack         = local.name
  key_target    = "${local.key}_ebs_grow"
}

check "auto_grow_requirements" {
  assert {
    # 02-shared 증설 Lambda는 03-compute output ebs_grow_check가 막음. 여기서는 Agent(디스크 사용률 지표)만 확인
    condition     = !local.grow_any || local.cwagent_enabled
    error_message = "EBS 자동 증설(${local.p})은 CloudWatch Agent(enable_cloudwatch_agent = true)가 디스크 사용률을 보내야 동작합니다."
  }
}
