# aws provider를 직접 쓰는 리소스가 없어도(Lambda는 02-shared ec2-ops로 이동) 이 모듈을 루트로 쓰는 테스트가 mock provider를 받도록 선언
terraform {
  required_providers {
    aws = {
      source = "hashicorp/aws"
    }
  }
}
