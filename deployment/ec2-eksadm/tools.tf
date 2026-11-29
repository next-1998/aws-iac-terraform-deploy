############################################################
# EKS 관리 도구 설치 (SSM 연결로 src/eks_tools.sh 실행)
#   00-bootstrap 도구 버킷 → sha256 확인 → /usr/local/bin. 같은 버전이 있으면 건너뜀
#   버전·sha256을 바꾸면 연결 내용이 바뀌어 다시 실행됨 (서버 재생성 불필요). sha256은 설치할 때만 확인 (같은 버전이 있으면 건너뜀)
#   kubeconfig(클러스터 연결)는 04-eks가 클러스터를 만든 뒤 설정
############################################################
locals {
  tool_lines = [for n in sort(keys(var.tools)) : join("|", [n, var.tools[n].version, var.tools[n].sha256])]
}

module "eks_tools" {
  source = "../../../aws-iac-terraform-module/module/management/aws-ssm-association-workload"

  associations = {
    "${local.np}-ssa-${local.purpose}tools-01" = {
      instance_ids = [module.ec2.ec2_instance.id]
      parameters = {
        commands = join("\n", [
          # 권한 정책 이름을 값으로 참조 → 정책이 붙은 뒤 실행 (depends_on 없이 순서 결정)
          "# policy: ${join(",", module.role_policy_eksadm.names)}",
          "BUCKET='${var.tools_bucket}'",
          "REGION='${data.aws_region.current.region}'",
          "TOOLS='${join("\n", local.tool_lines)}'",
          file("${path.module}/src/eks_tools.sh"),
        ])
      }
    }
  }
}
