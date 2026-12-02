############################################################
# PoC: OpenSearch Serverless 폐쇄망 확인 (버리는 코드)
#   단계 코드가 아니므로 module repo를 쓰지 않고 리소스를 직접 씀. 확인이 끝나면 destroy.
#   state는 로컬 (backend 없음). terraform.tfstate는 .gitignore로 커밋하지 않음
############################################################
terraform {
  required_version = ">= 1.9"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "6.74.0" # deploy repo와 같은 버전
    }
  }
}

provider "aws" {
  region = var.region

  default_tags {
    tags = {
      Purpose = "poc-aoss-closed-network"
      Owner   = var.name
    }
  }
}
