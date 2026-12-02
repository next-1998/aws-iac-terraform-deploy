############################################################
# 코드가 정하는 addon 설정 (eks_addon_configs보다 우선)
#   amazon-cloudwatch-observability : 지표만 (containerLogs 끔. 컨테이너 로그는 fluent-bit이 namespace별 그룹으로)
#   fluent-bit                      : Pod 로그 → /<VPC>/eks/<클러스터>/pod/<namespace> (eks_log_namespaces), 나머지 → /pod/_others
#                                     노드 로그(kubelet, containerd) → /<VPC>/eks/<클러스터>/node
#                                     로그 그룹은 eks-common이 미리 만듦 (auto_create_group Off), 디스크 버퍼(출력이 막혀도 유실 줄임)
#                                     taint가 있는 노드에도 뜸 (tolerations Exists)
############################################################
locals {
  log_prefix_eks = local.enabled ? "/${local.network.base.vpc_name}/eks/${local.np_eks}" : ""
  np_eks         = local.enabled ? "${local.network.base.name_prefix}-eks-${var.eks_cluster.key}-01" : ""
  region         = data.aws_region.current.region

  # tail 태그: kube.var.log.containers.<pod>_<namespace>_<container>-<id>.log (Pod 이름에는 '_'가 없음)
  fb_ns_outputs = [
    for ns in var.eks_log_namespaces : join("\n", [
      "[OUTPUT]",
      "    Name                cloudwatch_logs",
      "    Match_Regex         ^kube\\.var\\.log\\.containers\\.[^_]+_${ns}_.+",
      "    region              ${local.region}",
      "    log_group_name      ${local.log_prefix_eks}/pod/${ns}",
      "    log_stream_prefix   unknown-",
      "    log_stream_template $kubernetes['pod_name'].$kubernetes['container_name']",
      "    auto_create_group   Off",
      "    retry_limit         5",
    ])
  ]
  fb_others_match = length(var.eks_log_namespaces) == 0 ? "    Match               kube.*" : "    Match_Regex         ^kube\\.var\\.log\\.containers\\.[^_]+_(?!(${join("|", var.eks_log_namespaces)})_)[^_]+_.+"
  # OpenSearch 출력 (eks_logs_to_opensearch). 기본값은 homenic aws-for-fluent-bit 기준 (03-opensearch/README.md 6장)
  #   Serverless SigV4(aoss), Pod 로그만 (노드 로그 제외). 인덱스는 03-opensearch lifecycle 정책 대상
  #   인덱스를 namespace별로 나눔 (CloudWatch 로그 그룹과 같은 기준: eks_log_namespaces)
  #     eks_log_namespaces의 namespace → <클러스터>-<namespace>-YYYY-MM-DD
  #     나머지                         → <클러스터>-_others-YYYY-MM-DD   (namespace 이름에는 '_'가 없어 겹치지 않음)
  #     이유: OpenSearch는 인덱스 안에서 필드 이름마다 형식이 하나. 앱끼리 같은 필드를 다른 형식으로 쓰면 뒤에 온 로그가 거부됨
  #           → 충돌 범위를 namespace 안으로 줄임 (같은 namespace 안의 충돌과 _others 안의 충돌은 남음)
  #   CloudWatch 출력과 독립: OpenSearch가 막혀도 CloudWatch는 계속 (디스크 버퍼 한도까지 재시도, 넘으면 OpenSearch에서만 빠짐)
  os_all_namespaces = length(var.eks_opensearch_namespaces) == 0
  # 자기 인덱스를 갖는 namespace (OpenSearch로 보내는 것 중 eks_log_namespaces에 있는 것)
  os_split_namespaces = [for ns in var.eks_log_namespaces : ns if local.os_all_namespaces || contains(var.eks_opensearch_namespaces, ns)]
  # _others 인덱스로 가는 로그의 Match (없으면 null)
  os_rest_namespaces = [for ns in var.eks_opensearch_namespaces : ns if !contains(var.eks_log_namespaces, ns)]
  fb_os_others_match = (
    local.os_all_namespaces ? local.fb_others_match :
    length(local.os_rest_namespaces) > 0 ? "    Match_Regex         ^kube\\.var\\.log\\.containers\\.[^_]+_(${join("|", local.os_rest_namespaces)})_.+" : null
  )
  fb_os_targets = !local.os_enabled ? [] : concat(
    [for ns in local.os_split_namespaces : { match = "    Match_Regex         ^kube\\.var\\.log\\.containers\\.[^_]+_${ns}_.+", prefix = "${local.np_eks}-${ns}" }],
    local.fb_os_others_match == null ? [] : [{ match = local.fb_os_others_match, prefix = "${local.np_eks}-_others" }],
  )
  fb_os_outputs = [for t in local.fb_os_targets : join("\n", [
    "[OUTPUT]",
    "    Name                     opensearch",
    t.match,
    "    Host                     ${local.opensearch.host}",
    "    Port                     443",
    "    tls                      On",
    "    tls.verify               On",
    "    AWS_Auth                 On",
    "    AWS_Region               ${local.region}",
    "    AWS_Service_Name         aoss",
    "    Buffer_Size              5m",
    "    Logstash_Format          On",
    "    Logstash_Prefix          ${t.prefix}",
    "    Logstash_DateFormat      %Y-%m-%d",
    "    Time_Key                 @timestamp",
    "    Time_Key_Format          %Y-%m-%dT%H:%M:%S",
    "    Generate_ID              Off",
    "    Write_Operation          create",
    "    Suppress_Type_Name       On",
    "    Trace_Error              On",
    "    Retry_Limit              5",
    "    storage.total_limit_size 1G",
  ])]

  fb_outputs = join("\n\n", concat(local.fb_ns_outputs, local.fb_os_outputs, [
    join("\n", [
      "[OUTPUT]",
      "    Name                cloudwatch_logs",
      local.fb_others_match,
      "    region              ${local.region}",
      "    log_group_name      ${local.log_prefix_eks}/pod/_others",
      "    log_stream_prefix   unknown-",
      "    log_stream_template $kubernetes['namespace_name'].$kubernetes['pod_name'].$kubernetes['container_name']",
      "    auto_create_group   Off",
      "    retry_limit         5",
    ]),
    join("\n", [
      "[OUTPUT]",
      "    Name                cloudwatch_logs",
      "    Match               node.*",
      "    region              ${local.region}",
      "    log_group_name      ${local.log_prefix_eks}/node",
      "    log_stream_prefix   node-",
      "    log_stream_template $_HOSTNAME.$_SYSTEMD_UNIT",
      "    auto_create_group   Off",
      "    retry_limit         5",
    ]),
  ]))

  fluent_bit_config = {
    tolerations = [{ operator = "Exists" }]
    config = {
      service = join("\n", [
        "[SERVICE]",
        "    Daemon                    Off",
        "    Flush                     5",
        "    Log_Level                 info",
        "    Parsers_File              /fluent-bit/etc/parsers.conf",
        "    Parsers_File              /fluent-bit/etc/conf/custom_parsers.conf",
        "    HTTP_Server               On",
        "    HTTP_Listen               0.0.0.0",
        "    HTTP_Port                 2020",
        "    Health_Check              On",
        "    storage.path              /var/log/flb-storage/",
        "    storage.sync              normal",
        "    storage.backlog.mem_limit 50M",
      ])
      inputs = join("\n", [
        "[INPUT]",
        "    Name              tail",
        "    Tag               kube.*",
        "    Path              /var/log/containers/*.log",
        "    multiline.parser  docker, cri",
        "    DB                /var/log/flb_kube.db",
        "    Mem_Buf_Limit     20MB",
        "    Skip_Long_Lines   On",
        "    Refresh_Interval  10",
        "    storage.type      filesystem",
        "",
        "[INPUT]",
        "    Name              systemd",
        "    Tag               node.*",
        "    Path              /var/log/journal",
        "    Systemd_Filter    _SYSTEMD_UNIT=kubelet.service",
        "    Systemd_Filter    _SYSTEMD_UNIT=containerd.service",
        "    DB                /var/log/flb_journal.db",
        "    Read_From_Tail    On",
        "    storage.type      filesystem",
      ])
      filters = join("\n", [
        "[FILTER]",
        "    Name                kubernetes",
        "    Match               kube.*",
        "    Kube_Tag_Prefix     kube.var.log.containers.",
        "    Merge_Log           On",
        # 앱 JSON 필드를 log_processed 아래에 넣음 (AWS Container Insights 기본과 같음)
        #   최상위에 펼치면 앱의 @timestamp·kubernetes·time 같은 필드가 시스템 필드를 덮어씀 (OpenSearch 시간 왜곡)
        #   CloudWatch Logs Insights에서도 log_processed.<필드>로 조회
        "    Merge_Log_Key       log_processed",
        "    Keep_Log            Off",
        "    K8S-Logging.Parser  On",
        "    K8S-Logging.Exclude On",
        "    Labels              Off",
        "    Annotations         Off",
      ])
      outputs = local.fb_outputs
    }
  }

  # 코드 기본값 (사이트가 eks_addon_configs로 바꿀 수 있음)
  #   amazon-cloudwatch-observability: Application Signals 끔 (켜면 모든 Pod에 Java·Node·Python·.NET 계측 에이전트를 자동 주입)
  addon_default_configs = {
    "amazon-cloudwatch-observability" = { applicationSignals = { enabled = false } }
  }

  # 코드가 강제하는 값 (eks_addon_configs보다 우선)
  addon_code_configs = {
    "amazon-cloudwatch-observability" = { containerLogs = { enabled = false } }
    "fluent-bit"                      = local.fluent_bit_config
  }
}
