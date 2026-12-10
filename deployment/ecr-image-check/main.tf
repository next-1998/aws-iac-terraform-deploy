############################################################
# ecr-image-check: 레지스트리에 이미지·차트(태그)가 있는지 plan 때 확인 (조회만, 만드는 것 없음)
#   06-eks-pod(구성요소 이미지·oci 차트)와 07-eks-app(앱 이미지)이 같이 씀
#   같은 계정·리전 ECR만 확인합니다. 다른 계정 ECR·다른 레지스트리는 확인하지 못함 (same_ecr = false → 단계가 check 경고)
#   ECR 저장소 이름 = <레지스트리 경로 접두어>/<경로> (예: hw-iac/ecr-public/eks/aws-load-balancer-controller)
############################################################

data "aws_region" "current" {}
data "aws_caller_identity" "current" {}

locals {
  registry = trimsuffix(var.registry, "/")

  # <계정>.dkr.ecr.<리전>.amazonaws.com[/<접두어>] 이면 ECR
  ecr_match = regex("^(?:([0-9]{12})\\.dkr\\.ecr\\.([a-z0-9-]+)\\.amazonaws\\.com(?:/(.*))?)?", local.registry)
  account   = try(local.ecr_match[0], null)
  region    = try(local.ecr_match[1], null)
  prefix    = try(local.ecr_match[2], null)
  is_ecr    = local.account != null
  same_ecr  = local.is_ecr && local.account == data.aws_caller_identity.current.account_id && local.region == data.aws_region.current.region

  # 키 → { repo (ECR 저장소 이름), tag }
  repos = { for k, p in var.refs : k => {
    repo = join("/", compact([local.prefix, split(":", p)[0]]))
    tag  = split(":", p)[1]
  } }
}

data "aws_ecr_repositories" "this" {
  count = local.same_ecr && length(var.refs) > 0 ? 1 : 0
}

locals {
  existing_repos = toset(try(data.aws_ecr_repositories.this[0].names, []))
  # 있는 저장소만 태그를 읽음 (없는 저장소는 그대로 "없음"으로 잡힘)
  repos_to_read = local.same_ecr ? toset([for k, r in local.repos : r.repo if contains(local.existing_repos, r.repo)]) : toset([])
}

data "aws_ecr_images" "this" {
  for_each        = local.repos_to_read
  repository_name = each.key
}

locals {
  repo_tags = { for r, d in data.aws_ecr_images.this : r => toset(compact([for i in d.image_ids : try(i.image_tag, "")])) }
  missing = local.same_ecr ? sort(distinct([
    for k, r in local.repos : "${r.repo}:${r.tag}" if !contains(try(local.repo_tags[r.repo], toset([])), r.tag)
  ])) : []
}
