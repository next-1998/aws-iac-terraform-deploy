############################################################
# 관리용·서비스용 Pod 배치 (06-eks-pod·07-eks-app이 계약 값으로 읽음)
#   노드 역할: mgmt 칸 노드그룹 = mgmt, svc1~3 칸 = svc → 노드 라벨 iac/role (eks-nodegroup이 붙임, 사이트 labels보다 우선)
#   관리 노드가 따로 있으면(mgmt + svc 노드그룹이 함께) 강제 분리 (placement.separated = true):
#     관리 노드  : taint CriticalAddonsOnly=true:NoSchedule 자동 (AWS 권장 시스템 노드그룹 키) → toleration 없는 Pod(앱 등)는 못 올라옴
#     관리용 Pod : nodeSelector iac/role = mgmt + toleration (자격 + 지정). EKS addon은 catalog pin 위치에 코드가 넣음, 06-eks-pod는 계약 값을 씀
#     서비스용 Pod: nodeSelector iac/role = svc (07-eks-app). 서비스 노드는 자동 taint 없음 (서비스별 전용 노드가 필요하면 사이트가 taints로)
#   mgmt 칸 노드그룹만 있으면 같은 노드 공유: taint·selector·toleration 모두 없음
#   DaemonSet(vpc-cni, kube-proxy, fluent-bit, 노드 에이전트)은 모든 노드에 떠야 하므로 nodeSelector를 넣지 않음
#   ⚠️ addon별 키 위치(pin)와 DaemonSet의 taint 허용 여부는 실계정에서 확인 필요 (describe-addon-configuration, 관리 노드에 DaemonSet Pod가 뜨는지)
############################################################
locals {
  role_label_key = "iac/role"
  node_roles     = { for k, v in local.node_groups : k => v.slot == "mgmt" ? "mgmt" : "svc" }

  placement_separated = contains(values(local.node_roles), "mgmt") && contains(values(local.node_roles), "svc")

  mgmt_taint      = { key = "CriticalAddonsOnly", value = "true", effect = "NO_SCHEDULE" }     # EKS 노드그룹 API 표기
  mgmt_toleration = { key = "CriticalAddonsOnly", operator = "Exists", effect = "NoSchedule" } # Kubernetes Pod 표기

  # 노드그룹마다 코드가 더할 taint (분리될 때 관리 노드만)
  role_taints = { for k, r in local.node_roles : k => local.placement_separated && r == "mgmt" ? [local.mgmt_taint] : [] }

  placement = {
    separated        = local.placement_separated
    label_key        = local.role_label_key
    mgmt_selector    = local.placement_separated ? { (local.role_label_key) = "mgmt" } : {}
    svc_selector     = local.placement_separated ? { (local.role_label_key) = "svc" } : {}
    mgmt_tolerations = local.placement_separated ? [local.mgmt_toleration] : []
    mgmt_taint       = local.placement_separated ? "CriticalAddonsOnly=true:NoSchedule" : null
  }

  # 관리용 addon 배치 설정 (catalog pin 위치에 nodeSelector + toleration). 사이트 eks_addon_configs의 같은 위치 값과 합침 (배치 값 우선)
  addon_pin_value = { nodeSelector = local.placement.mgmt_selector, tolerations = local.placement.mgmt_tolerations }
  addon_placement_configs = {
    # 최상위("")와 하위 위치(controller 등)는 값 모양이 달라 따로 만들어 합침 (조건식 하나로 고르면 타입 불일치)
    for n, v in local.addons_enabled : n => merge(
      merge({}, [for p in local.addon_catalog[n].pin : local.addon_pin_value if p == ""]...),
      merge({}, [for p in local.addon_catalog[n].pin : { (p) = merge(try(jsondecode(var.eks_addon_configs[n])[p], {}), local.addon_pin_value) } if p != ""]...),
    ) if local.placement_separated && length(try(local.addon_catalog[n].pin, [])) > 0 # 분리될 때만 (조건을 필터로: 빈 값과 타입이 달라 조건식 불가)
  }
}
