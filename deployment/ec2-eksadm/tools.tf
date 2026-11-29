############################################################
# 운영 도구 설치 (EKS 관리 + bastion 역할: kubectl, helm, k9s, docker, awscli + OS 패키지 git)
#   SSM 문서 <np>-ssd-eksadmtools-01
#     1) aws:downloadContent : SSM Agent가 도구 버킷에서 파일을 받음 (instance role 권한, S3 gateway endpoint)
#                              서버에 AWS CLI가 없어도 됨 → awscli 자체도 이렇게 설치
#     2) aws:runShellScript  : src/tools_install.sh (OS 패키지 설치, sha256 확인 → 설치. 같은 버전이 있으면 건너뜀)
#   SSM 연결 <np>-ssa-eksadmtools-01 이 서버에 실행
#   도구·버전·sha256을 바꾸면 문서가 바뀌고, 연결 파라미터(revision = 문서 해시)도 바뀌어 다시 실행됨 (서버 재생성 불필요)
#   kubeconfig(클러스터 연결)는 04-eks가 클러스터를 만든 뒤 설정
############################################################

# 서버 아키텍처 (AMI 기준): 버킷 경로 linux-amd64 / linux-arm64
data "aws_ami" "this" {
  filter {
    name   = "image-id"
    values = [var.ami]
  }
}

locals {
  tool_arch = data.aws_ami.this.architecture == "arm64" ? "arm64" : "amd64"

  # 도구 표 (이름 → 버킷에 올리는 파일 이름). 설치 방식은 스크립트가 이름으로 정함
  tool_files = {
    kubectl = "kubectl"
    helm    = "helm"
    k9s     = "k9s"
    docker  = "docker.tgz"
    awscli  = "awscli.zip"
  }

  tool_dir    = "/var/tmp/iac-tools"
  install_any = length(var.tools) > 0 || length(var.packages) > 0
  tools = {
    for n, t in var.tools : n => {
      version = t.version
      sha256  = t.sha256
      key     = "${n}/${t.version}/linux-${local.tool_arch}/${local.tool_files[n]}"
      dest    = "${local.tool_dir}/${n}/${t.version}"
    }
  }

  # 스크립트 입력: <도구>|<버전>|<sha256>|<받은 위치>|<파일 이름>
  tool_lines = [for n in sort(keys(local.tools)) : join("|", [n, local.tools[n].version, local.tools[n].sha256, local.tools[n].dest, local.tool_files[n]])]

  tools_document = jsonencode({
    schemaVersion = "2.2"
    description   = "${var.name}: install tools from the tools bucket (download by SSM Agent, sha256 check)"
    parameters = {
      revision = { type = "String", default = "", description = "Changes when tools or permissions change (forces a re-run)" }
    }
    mainSteps = concat(
      [for n in sort(keys(local.tools)) : {
        action = "aws:downloadContent"
        name   = "download_${n}"
        inputs = {
          sourceType      = "S3"
          sourceInfo      = jsonencode({ path = "https://s3.${data.aws_region.current.region}.amazonaws.com/${var.tools_bucket}/${local.tools[n].key}" })
          destinationPath = local.tools[n].dest
        }
      }],
      [{
        action = "aws:runShellScript"
        name   = "install"
        inputs = {
          timeoutSeconds = "1800"
          # 스크립트에 {{ }}를 쓰지 않음 (SSM 문서 파라미터 문법)
          runCommand = concat([
            "# revision: {{ revision }}",
            "TOOLS='${join("\n", local.tool_lines)}'",
            "DOCKER_DATA_ROOT='${var.docker_data_root == null ? "" : var.docker_data_root}'",
            "PACKAGES='${join(" ", sort(var.packages))}'",
          ], split("\n", file("${path.module}/src/tools_install.sh")))
        }
      }],
    )
  })
}

module "tools_document" {
  source = "../../../aws-iac-terraform-module/module/management/aws-ssm-document-workload"
  count  = local.install_any ? 1 : 0

  name    = "${local.np}-ssd-${local.purpose}tools-01"
  content = local.tools_document

  common_tags   = var.common_tags
  resource_tags = local.resource_tags
  site          = local.site
  stack         = var.name
  key_target    = "${local.key}_tools"
}

module "tools_install" {
  source = "../../../aws-iac-terraform-module/module/management/aws-ssm-association-workload"

  associations = local.install_any ? {
    "${local.np}-ssa-${local.purpose}tools-01" = {
      instance_ids  = [module.ec2.ec2_instance.id]
      document_name = module.tools_document[0].name
      # 문서 해시 + 권한 정책 이름을 값으로 참조 → 문서·정책이 생긴 뒤 실행되고, 문서가 바뀌면 다시 실행 (depends_on 없이)
      parameters = {
        revision = "${module.tools_document[0].hash}|${join(",", module.role_policy_eksadm.names)}"
      }
    }
  } : {}
}
