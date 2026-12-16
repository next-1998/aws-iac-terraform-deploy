############################################################
# EKS addon 목록
#   켜기·끄기·버전: src/addons.csv (no, name, enabled, version, memo). 파일이 없으면 아래 기본값(default)
#   addon별 설정 JSON: tfvars eks_addon_configs (addon 이름 → JSON 문자열)
#   권한(Pod Identity 역할)·설치 순서는 코드가 addon 이름으로 정함 (아래 catalog)
#   05-eks-node는 노드그룹 뒤에 까는 addon만 (vpc-cni, kube-proxy, eks-pod-identity-agent는 04-eks)
############################################################
locals {
  p = "arn:${data.aws_partition.current.partition}:iam::aws:policy"

  # phase   : base = 노드보다 먼저 (노드가 Ready가 되는 데 필요), node = 노드그룹 뒤
  # roles   : Pod Identity 역할 키 → { sa = 서비스 계정, policies = 관리형 정책, template = eks-common/policies/pod-<template>.json.tftpl }
  # after   : 먼저 있어야 할 addon (켜져 있어야 함)
  # public_image: 이미지를 ECR Public(public.ecr.aws, 인터넷)에서 받음 → 인터넷이 없는 VPC(enable_public = false)에서는 설치 안 됨 (plan에서 막음)
  # separate: addon이 Pod Identity 연결 파라미터를 받지 않음 (community addon) → 따로 연결 (namespace = addon 기본 namespace)
  # default : CSV가 없을 때 켤지 (협의된 기본 설치 목록)
  # pin     : 관리 노드가 따로 있을 때(placement.separated) nodeSelector(iac/role = mgmt)·toleration(CriticalAddonsOnly)을 넣을 설정 위치
  #           "" = 최상위, "controller" = controller 아래 등. 관리용 Deployment만 (DaemonSet은 모든 노드에 떠야 하므로 넣지 않음)
  #           키 위치는 addon 설정 스키마(aws eks describe-addon-configuration)로 확인 (2026-12-03 실계정: coredns·ebs/efs controller·metrics-server·kube-state-metrics·cloudwatch manager·cert-manager(최상위·webhook·cainjector. startupapicheck는 스키마에 없음))
  # 노드보다 먼저 까는 addon은 04-eks(클러스터)가 관리. 이 단계 CSV에 넣으면 plan에서 막음
  base_addon_names = ["vpc-cni", "kube-proxy", "eks-pod-identity-agent"]

  addon_catalog = {
    "coredns"                                 = { phase = "node", default = true, required = true, pin = [""] }
    "aws-ebs-csi-driver"                      = { phase = "node", default = true, pin = ["controller"], roles = { ebscsi = { sa = "ebs-csi-controller-sa", policies = ["${local.p}/AmazonEBSCSIDriverPolicyV2"], template = "ebs-kms" } } }
    "aws-efs-csi-driver"                      = { phase = "node", default = true, pin = ["controller"], roles = { efscsi = { sa = "efs-csi-controller-sa", policies = ["${local.p}/service-role/AmazonEFSCSIDriverPolicy"] }, efsnode = { sa = "efs-csi-node-sa", policies = ["${local.p}/AmazonElasticFileSystemsUtils"] } } }
    "aws-mountpoint-s3-csi-driver"            = { phase = "node", default = false, roles = { s3csi = { sa = "s3-csi-driver-sa", policies = [] } } } # 버킷 권한은 eks_addon_policy_arns.s3csi
    "aws-fsx-csi-driver"                      = { phase = "node", default = false, pin = ["controller"], roles = { fsxcsi = { sa = "fsx-csi-controller-sa", policies = ["${local.p}/AmazonFSxFullAccess"] } } }
    "aws-ec2-local-instance-store-csi-driver" = { phase = "node", default = false }
    "snapshot-controller"                     = { phase = "node", default = false, pin = [""] }
    "amazon-cloudwatch-observability"         = { phase = "node", default = true, pin = ["manager"], roles = { cwagent = { sa = "cloudwatch-agent", policies = ["${local.p}/CloudWatchAgentServerPolicy"] } } }
    "eks-node-monitoring-agent"               = { phase = "node", default = true }
    "adot"                                    = { phase = "node", default = false, public_image = true, after = ["cert-manager"], roles = { adotprom = { sa = "adot-col-prom-metrics", policies = ["${local.p}/AmazonPrometheusRemoteWriteAccess", "${local.p}/CloudWatchAgentServerPolicy"] }, adototlp = { sa = "adot-col-otlp-ingest", policies = ["${local.p}/AWSXrayWriteOnlyAccess"] }, adotlogs = { sa = "adot-col-container-logs", policies = ["${local.p}/CloudWatchAgentServerPolicy"] } } }
    "aws-network-flow-monitoring-agent"       = { phase = "node", default = true, roles = { nfm = { sa = "aws-network-flow-monitor-agent-service-account", policies = ["${local.p}/CloudWatchNetworkFlowMonitorAgentPublishPolicy"] } } }
    "aws-secrets-store-csi-driver-provider"   = { phase = "node", default = false }
    "aws-guardduty-agent"                     = { phase = "node", default = false }
    "aws-privateca-connector-for-kubernetes"  = { phase = "node", default = false, pin = [""], roles = { pca = { sa = "aws-privateca-issuer", policies = ["${local.p}/AWSPrivateCAConnectorForKubernetesPolicy"] } } }
    "metrics-server"                          = { phase = "node", default = true, pin = [""] }
    "kube-state-metrics"                      = { phase = "node", default = true, pin = [""] }
    "prometheus-node-exporter"                = { phase = "node", default = false }
    "fluent-bit"                              = { phase = "node", default = true, namespace = "fluent-bit", roles = { fluentbit = { sa = "fluent-bit", policies = [], template = "fluentbit", separate = true } } }
    "cert-manager"                            = { phase = "node", default = true, pin = ["", "webhook", "cainjector"] }
    "external-dns"                            = { phase = "node", default = false, pin = [""], namespace = "external-dns", roles = { extdns = { sa = "external-dns", policies = [], template = "externaldns", separate = true } } }
  }
}

############################################################
# src/addons.csv 읽기 (열: no, name, enabled, version, memo)
############################################################
variable "addons_csv" {
  description = "addon 목록 CSV 내용 (테스트용). null이면 src/addons.csv (없으면 코드 기본값)"
  type        = string
  default     = null
}

locals {
  addons_csv_text = trimprefix(replace(var.addons_csv != null ? var.addons_csv : module.addons_csv_src.content, "\r\n", "\n"), "﻿")
  addons_csv_rows = trimspace(local.addons_csv_text) == "" ? [] : csvdecode(local.addons_csv_text)
  addons_from_csv = length(local.addons_csv_rows) > 0

  addons_csv_parsed = [
    for i, r in local.addons_csv_rows : {
      line    = i + 2
      no      = trimspace(try(r.no, ""))
      name    = lower(trimspace(try(r.name, "")))
      enabled = lower(trimspace(try(r.enabled, "")))
      version = trimspace(try(r.version, ""))
    } if trimspace(join("", [for k, v in r : v if k != "memo"])) != ""
  ]
  addons_csv_checks = [
    for r in local.addons_csv_parsed : {
      r = r
      ok = {
        no      = can(regex("^[1-9][0-9]*$", r.no)) && length([for x in local.addons_csv_parsed : x if x.no == r.no]) == 1
        name    = contains(keys(local.addon_catalog), r.name) && length([for x in local.addons_csv_parsed : x if x.name == r.name]) == 1
        enabled = contains(["true", "false"], r.enabled)
        version = r.version == "" || can(regex("^v[0-9]+\\.[0-9]+\\.[0-9]+-eksbuild\\.[0-9]+$", r.version))
      }
    }
  ]
  addons_csv_messages = {
    no      = "no는 1 이상 정수이고 중복되면 안 됨"
    name    = "name은 지원하는 addon 이름이고 중복되면 안 됨 (목록: README 또는 04-eks/addons.tf)"
    enabled = "enabled는 true 또는 false"
    version = "version은 vX.Y.Z-eksbuild.N 형식 또는 빈칸(클러스터 버전의 EKS 기본 버전)"
  }
  addons_csv_errors = concat(
    local.addons_from_csv && !alltrue([for c in ["no", "name", "enabled"] : contains(keys(local.addons_csv_rows[0]), c)]) ? ["필수 열 없음: no, name, enabled (헤더 예: src/addons.example.csv)"] : [],
    flatten([for c in local.addons_csv_checks : [for k, ok in c.ok : "${c.r.line}행(${c.r.name}): ${local.addons_csv_messages[k]}" if !ok && !contains(local.base_addon_names, c.r.name)]]),
    [for r in local.addons_csv_parsed : "${r.line}행(${r.name}): 노드보다 먼저 까는 addon은 04-eks에서 관리합니다 (eks_cluster 또는 cluster.csv의 버전 열). 이 CSV에서 빼세요" if contains(local.base_addon_names, r.name)],
  )

  # 켤 addon → 버전 (빈칸이면 null = 클러스터 버전의 기본 버전)
  addons_enabled = local.addons_from_csv ? {
    for r in local.addons_csv_parsed : r.name => (r.version == "" ? null : r.version) if r.enabled == "true" && contains(keys(local.addon_catalog), r.name)
    } : {
    for n, a in local.addon_catalog : n => null if a.default
  }

  addons_missing_required = [for n, a in local.addon_catalog : n if try(a.required, false) && !contains(keys(local.addons_enabled), n)]
  addons_missing_after    = flatten([for n, v in local.addons_enabled : [for d in try(local.addon_catalog[n].after, []) : "${n} ← ${d}" if !contains(keys(local.addons_enabled), d)]])
}

locals {
  # 인터넷이 없는 VPC에서 켠 ECR Public 이미지 addon
  addons_public_blocked = local.enabled && !try(local.network.base.enable_public, false) ? [for n, v in local.addons_enabled : n if try(local.addon_catalog[n].public_image, false)] : []
}

# 환경별 파일: src/addons.<environment>.csv → 없으면 src/addons.csv (deployment/csv-file)
module "addons_csv_src" {
  source      = "../deployment/csv-file"
  path        = "${path.module}/src/addons.csv"
  environment = var.environment
  label       = "05-eks-node/src"
}
