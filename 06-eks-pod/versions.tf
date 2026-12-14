terraform {
  required_version = ">= 1.17" # 최신 버전 기준 (tf1.17-aws6 브랜치)

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "6.74.0"
    }
    kubernetes = {
      source  = "hashicorp/kubernetes"
      version = "3.6.0"
    }
    helm = {
      source  = "hashicorp/helm"
      version = "3.3.0"
    }
  }

  # state 저장 위치: 00-bootstrap 버킷의 <site>/<단계>/terraform.tfstate
  # terraform init -backend-config=backend.hcl  (backend.hcl.example 참고)
  backend "s3" {}
}

provider "aws" {
  region = var.region

  # 사이트 공통 태그 (변경 태그). 고정 태그는 각 모듈이 붙입니다.
  default_tags {
    tags = merge(var.common_tags, {
      Site        = var.site
      Environment = var.environment
    })
  }
}

############################################################
# Kubernetes 접속 (deployment/eks-k8s-access: 04-eks 주소·CA + aws eks get-token)
#   EKS API는 private 전용 → VPC 안(eksadm) 또는 EKS 주소에 닿는 실행 서버에서 실행 (README "실행 위치")
#   단계를 끄면(local.enabled = false) 접속 값이 비지만, 쓰는 리소스가 없어 접속하지 않음
############################################################
locals {
  k8s = try(module.eks_access[0].connection, null)
}

provider "kubernetes" {
  host                   = try(local.k8s.host, null)
  cluster_ca_certificate = try(local.k8s.cluster_ca_certificate, null)

  exec {
    api_version = "client.authentication.k8s.io/v1beta1"
    command     = "aws"
    args        = try(local.k8s.exec.args, [])
  }
}

provider "helm" {
  # oci 차트 ECR 인증 (platform.tf). provider 설정이라 state·plan 차이에 안 들어감
  registries = local.chart_registries
  kubernetes = {
    host                   = try(local.k8s.host, null)
    cluster_ca_certificate = try(local.k8s.cluster_ca_certificate, null)
    exec = {
      api_version = "client.authentication.k8s.io/v1beta1"
      command     = "aws"
      args        = try(local.k8s.exec.args, [])
    }
  }
}
