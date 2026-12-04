############################################################
# eks-k8s-access (06-eks-pod·07-eks-app 공용)
#   04-eks·05-eks-node 계약 값으로 kubernetes/helm provider 접속 정보와 Pod 배치 값을 만듦
#   리소스를 만들지 않음 (provider 없음). provider 블록은 단계 루트 versions.tf에 둠 (Terraform은 모듈이 provider를 넘겨줄 수 없음)
#   입력 오류는 output errors로 돌려줌 → 단계 루트 output precondition이 막음 (단계 테스트가 expect_failures로 확인할 수 있게)
#
#   실행 위치와 무관: 클러스터 주소·CA는 04-eks 계약, 토큰은 실행 자격 증명으로 `aws eks get-token`
#     - eksadm(VPC 안)에서 실행: eksadm 역할은 04-eks가 이미 클러스터 관리자로 등록, API 443도 허용
#     - VPC 밖 실행 서버(DevOps 계정 등, TGW): 클러스터 SG 443 허용(04-eks sg_rules.csv), 관리자 등록(admin_role_arns),
#       EKS private 주소 DNS(Route 53 Resolver)가 먼저 있어야 함 → 각 단계 README "실행 위치"
############################################################
locals {
  cluster_name = try(var.cluster.cluster_name, null)

  token_args = concat(
    ["eks", "get-token", "--cluster-name", coalesce(local.cluster_name, "-"), "--region", var.region, "--output", "json"],
    var.exec_role_arn != null ? ["--role-arn", var.exec_role_arn] : [],
  )

  placement = try(var.nodes.placement, null)
  separated = try(local.placement.separated, false)

  errors = compact([
    !can(regex("^https://", var.cluster.endpoint)) || !can(base64decode(var.cluster.certificate_authority)) ?
    "04-eks 계약에 클러스터 주소(endpoint)나 CA(certificate_authority)가 없습니다. 04-eks를 먼저 apply하세요." : "",
    try(var.nodes.cluster_name, null) != local.cluster_name ?
    "05-eks-node 계약이 없거나 다른 클러스터 값입니다 (04-eks: ${coalesce(local.cluster_name, "없음")}, 05-eks-node: ${coalesce(try(var.nodes.cluster_name, null), "없음")}). 05-eks-node를 먼저 apply하세요." : "",
    var.exec_role_arn != null && !can(regex("^arn:aws[a-z-]*:iam::[0-9]{12}:role/.+$", coalesce(var.exec_role_arn, "-"))) ?
    "토큰용 역할(exec_role_arn)은 IAM 역할 ARN(arn:aws:iam::<계정>:role/<이름>)이어야 합니다: ${coalesce(var.exec_role_arn, "-")}" : "",
  ])
}
