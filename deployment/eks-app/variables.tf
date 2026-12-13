variable "apps" {
  description = <<-EOT
    앱 (이름 → 값). 단계 루트가 검사·정리한 값
      namespace, image (레지스트리까지 붙은 전체 주소:태그), replicas, cpu, memory, cpu_limit, memory_limit,
      port (null이면 Service·Ingress 없음), ingress { host, path, scheme } (null이면 없음), env, run_as_root
  EOT
  type = map(object({
    namespace    = string
    image        = string
    replicas     = number
    cpu          = string
    memory       = string
    cpu_limit    = optional(string)
    memory_limit = optional(string)
    port         = optional(number)
    ingress = optional(object({
      host   = optional(string)
      path   = string
      scheme = string
    }))
    env         = optional(map(string), {})
    run_as_root = optional(bool, false)
  }))
}

variable "namespaces" {
  description = "만들 namespace → 라벨 (Pod Security 라벨 등)"
  type        = map(map(string))
}

variable "placement" {
  description = "서비스용 Pod 배치 (eks-k8s-access placement.svc: node_selector, tolerations)"
  type = object({
    node_selector = map(string)
    tolerations   = list(any)
  })
}

variable "ingress_class" {
  description = "Ingress에 쓸 IngressClass (06-eks-pod 계약 ingress_class). Ingress가 없으면 null"
  type        = string
  default     = null
}

variable "ingress_alb" {
  description = "Ingress가 ALB(LB Controller)를 만드는지. true면 ALB 주석(scheme, target-type ip)을 붙임. 06 Istio gateway가 받으면 false"
  type        = bool
  default     = true
}
