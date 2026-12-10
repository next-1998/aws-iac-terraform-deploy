variable "registry" {
  description = "이미지·차트를 둔 레지스트리 (경로 접두어까지, 예: <계정>.dkr.ecr.<리전>.amazonaws.com/<접두어>)"
  type        = string
}

variable "refs" {
  description = "확인할 것: 키 → 레지스트리 아래 \"<경로>:<태그>\" (예: { \"image:lbc\" = \"ecr-public/eks/aws-load-balancer-controller:v3.7.1\" })"
  type        = map(string)
  default     = {}

  validation {
    condition     = alltrue([for p in values(var.refs) : can(regex("^[^:]+:[^:]+$", p))])
    error_message = "refs 값은 \"<경로>:<태그>\" 형식이어야 합니다."
  }
}
