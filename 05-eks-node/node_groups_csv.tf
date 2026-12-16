############################################################
# 노드그룹 CSV (선택): src/node_groups.csv — 노드그룹마다 한 줄
#   형식: src/node_groups.example.csv, 열 설명은 src/README.md
#   한 노드그룹은 tfvars(eks_node_groups)나 CSV 한 곳에만 적음 (같은 이름이면 plan에서 막힘)
#   여러 값은 ; (instance_types, labels, taints). labels: k=v;k=v / taints: key=value:NoSchedule;key:NoExecute
#   iac/role 라벨과 관리 노드 taint(CriticalAddonsOnly)는 코드가 자동으로 붙임 (placement.tf)
############################################################
variable "node_groups_csv" {
  description = "노드그룹 CSV 내용 (테스트용). null이면 src/node_groups.csv를 읽음 (없으면 CSV 노드그룹 없음)"
  type        = string
  default     = null
}

locals {
  # Excel "CSV UTF-8" 저장 시 붙는 BOM과 Windows 줄바꿈 제거
  ng_csv_text = trimprefix(replace(var.node_groups_csv != null ? var.node_groups_csv : module.node_groups_csv_src.content, "\r\n", "\n"), "﻿")
  ng_csv_rows = trimspace(local.ng_csv_text) == "" ? [] : csvdecode(local.ng_csv_text)

  ng_csv_cols = ["no", "name", "slot", "instance_types", "min_size", "desired_size", "max_size", "disk_size", "capacity_type", "architecture", "ami_id", "labels", "taints", "metadata_hop_limit", "max_unavailable"]
  ng_csv_parsed = [
    for i, r in local.ng_csv_rows : merge(
      { line = i + 2 }, # 헤더가 1행
      { for c in local.ng_csv_cols : c => trimspace(try(r[c], "")) },
    ) if trimspace(join("", [for k, v in r : v if k != "memo"])) != "" # 빈 행은 건너뜀
  ]

  taint_effects = { NoSchedule = "NO_SCHEDULE", NoExecute = "NO_EXECUTE", PreferNoSchedule = "PREFER_NO_SCHEDULE", NO_SCHEDULE = "NO_SCHEDULE", NO_EXECUTE = "NO_EXECUTE", PREFER_NO_SCHEDULE = "PREFER_NO_SCHEDULE" }
  ng_csv_items = [
    for r in local.ng_csv_parsed : merge(r, {
      types       = [for x in split(";", r.instance_types) : trimspace(x) if trimspace(x) != ""]
      label_items = [for x in split(";", r.labels) : trimspace(x) if trimspace(x) != ""]
      taint_items = [for x in split(";", r.taints) : trimspace(x) if trimspace(x) != ""]
      nums        = { for c in ["min_size", "desired_size", "max_size", "disk_size", "metadata_hop_limit", "max_unavailable"] : c => r[c] == "" ? null : (can(regex("^[0-9]+$", r[c])) ? tonumber(r[c]) : -1) }
    })
  ]

  ng_csv_checks = [
    for r in local.ng_csv_items : {
      r = r
      ok = {
        no             = can(regex("^[1-9][0-9]*$", r.no)) && length([for x in local.ng_csv_items : x if x.no == r.no]) == 1
        name           = can(regex("^[a-z][a-z0-9]{0,9}$", r.name)) && length([for x in local.ng_csv_items : x if x.name == r.name]) == 1
        slot           = contains(["mgmt", "svc1", "svc2", "svc3"], r.slot)
        instance_types = length(r.types) > 0
        numbers        = alltrue([for c, v in r.nums : v == null || v >= 0])
        sizes          = coalesce(r.nums.min_size, 2) <= coalesce(r.nums.desired_size, 2) && coalesce(r.nums.desired_size, 2) <= coalesce(r.nums.max_size, 3) && coalesce(r.nums.max_size, 3) >= 1
        capacity_type  = contains(["", "ON_DEMAND", "SPOT"], upper(r.capacity_type))
        architecture   = contains(["", "x86_64", "arm64"], r.architecture)
        ami_id         = r.ami_id == "" || can(regex("^ami-[0-9a-f]{8,17}$", r.ami_id))
        labels         = alltrue([for x in r.label_items : can(regex("^[^=]+=.*$", x))])
        taints         = alltrue([for x in r.taint_items : can(regex("^([^=:]+)(=[^:]*)?:([A-Za-z_]+)$", x)) && contains(keys(local.taint_effects), try(regex("^[^:]+:([A-Za-z_]+)$", x)[0], ""))])
        hop_limit      = r.nums.metadata_hop_limit == null || contains([1, 2], coalesce(r.nums.metadata_hop_limit, 2))
      }
    }
  ]
  ng_csv_messages = {
    no             = "no는 1 이상 정수이고 중복되면 안 됨"
    name           = "name은 소문자로 시작하는 소문자·숫자 10자 이하이고 중복되면 안 됨"
    slot           = "slot은 mgmt, svc1, svc2, svc3 중 하나"
    instance_types = "instance_types가 비어 있음 (여러 개는 ;)"
    numbers        = "숫자 열(min_size, desired_size, max_size, disk_size, metadata_hop_limit, max_unavailable)은 0 이상 정수"
    sizes          = "min_size <= desired_size <= max_size (max_size >= 1)"
    capacity_type  = "capacity_type은 ON_DEMAND 또는 SPOT"
    architecture   = "architecture는 x86_64 또는 arm64"
    ami_id         = "ami_id는 ami-로 시작하는 AMI ID"
    labels         = "labels는 k=v;k=v 형식"
    taints         = "taints는 key=value:NoSchedule (NoSchedule | NoExecute | PreferNoSchedule) 형식, 여러 개는 ;"
    hop_limit      = "metadata_hop_limit은 1 또는 2"
  }
  ng_csv_dups = [for r in local.ng_csv_items : r.name if contains(keys(var.eks_node_groups), r.name)]
  ng_csv_errors = concat(
    length(local.ng_csv_rows) > 0 && !alltrue([for c in ["no", "name", "slot", "instance_types"] : contains(keys(local.ng_csv_rows[0]), c)]) ? ["필수 열 없음: no, name, slot, instance_types (헤더 예: src/node_groups.example.csv)"] : [],
    flatten([for c in local.ng_csv_checks : [for k, ok in c.ok : "${c.r.line}행(${c.r.name}): ${local.ng_csv_messages[k]}" if !ok]]),
    [for n in local.ng_csv_dups : "${n}: tfvars eks_node_groups와 CSV에 둘 다 있음 (한 곳에만)"],
  )

  # CSV 노드그룹 → tfvars와 같은 모양 (빈칸은 tfvars 기본값과 같게)
  ng_csv_groups = length(local.ng_csv_errors) > 0 ? {} : {
    for r in local.ng_csv_items : r.name => {
      slot               = r.slot
      instance_types     = r.types
      min_size           = coalesce(r.nums.min_size, 2)
      desired_size       = coalesce(r.nums.desired_size, 2)
      max_size           = coalesce(r.nums.max_size, 3)
      disk_size          = coalesce(r.nums.disk_size, 50)
      ami_id             = r.ami_id == "" ? null : r.ami_id
      architecture       = r.architecture == "" ? "x86_64" : r.architecture
      capacity_type      = r.capacity_type == "" ? "ON_DEMAND" : upper(r.capacity_type)
      labels             = { for x in r.label_items : trimspace(split("=", x)[0]) => trimspace(join("=", slice(split("=", x), 1, length(split("=", x))))) }
      taints             = [for x in r.taint_items : { key = regex("^([^=:]+)", x)[0], value = can(regex("^[^=:]+=([^:]*):", x)) ? regex("^[^=:]+=([^:]*):", x)[0] : null, effect = local.taint_effects[regex(":([A-Za-z_]+)$", x)[0]] }]
      metadata_hop_limit = coalesce(r.nums.metadata_hop_limit, 2)
      max_unavailable    = coalesce(r.nums.max_unavailable, 33)
    }
  }

  # 이 단계가 쓰는 노드그룹: tfvars + CSV
  node_groups = merge(var.eks_node_groups, local.ng_csv_groups)
}

# 환경별 파일: src/node_groups.<environment>.csv → 없으면 src/node_groups.csv (deployment/csv-file)
module "node_groups_csv_src" {
  source      = "../deployment/csv-file"
  path        = "${path.module}/src/node_groups.csv"
  environment = var.environment
  label       = "05-eks-node/src"
}
