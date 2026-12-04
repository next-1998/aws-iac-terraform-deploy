############################################################
# 04-eks 입력 (클러스터). 노드그룹·addon은 05-eks-node
############################################################

variable "kms_key_administrators" {
  description = "EKS 키 관리자 IAM ARN 목록 (비우면 계정 root 정책으로만 관리)"
  type        = list(string)
  default     = []
}

variable "eks_cluster" {
  description = <<-EOT
    EKS 클러스터 (프로젝트당 하나). null이면 만들지 않음. 이름 <접두어>-eks-<key>-01. src/cluster.csv로도 넣을 수 있음 (둘 중 한 곳)
      kubernetes_version     : 필수 협의값. Kubernetes 버전 (예: 1.37). minor를 올리면 업그레이드 (한 번에 1단계, 노드·addon도 따라 올라감)
      service_ipv4_cidr      : 필수 협의값. Service 대역 (사내망·VPC 대역과 겹치면 안 됨. 바꾸면 클러스터 교체)
      support_type           : STANDARD (기본) | EXTENDED (표준 지원 이후 연장, 추가 비용)
      endpoint_public_access : API 공개 (기본 false = private만)
      admin_role_arns        : 클러스터 관리자로 등록할 IAM 역할 (콘솔 관리자 등). Terraform 실행 역할과 EKS 관리 서버(eksadm)는 자동 등록
      backup_plans           : AWS Backup 플랜 (02-shared). 클러스터 상태(Kubernetes 리소스)와 PV를 백업. 예: ["daily"]
      log_retention_days     : 컨트롤 플레인 로그 보관 일수 (S3에는 계정 정책대로 장기 보관)
      control_plane_node_group : 컨트롤 플레인 ENI 서브넷. 태그 Use-eks-<값> 서브넷이 있으면 그 서브넷, 없으면 내부 대역 mgmt 칸 (기본 mgmt, 05-eks-node mgmt 노드그룹 이름과 맞춤)
      vpc_cni_version, kube_proxy_version, pod_identity_agent_version : 노드보다 먼저 까는 addon 버전 (비우면 클러스터 버전의 EKS 기본 버전)
  EOT
  type = object({
    key                        = optional(string, "main")
    kubernetes_version         = string
    service_ipv4_cidr          = string
    support_type               = optional(string, "STANDARD")
    endpoint_public_access     = optional(bool, false)
    public_access_cidrs        = optional(list(string), [])
    admin_role_arns            = optional(list(string), [])
    backup_plans               = optional(list(string), [])
    log_retention_days         = optional(number, 14)
    control_plane_node_group   = optional(string, "mgmt")
    vpc_cni_version            = optional(string)
    kube_proxy_version         = optional(string)
    pod_identity_agent_version = optional(string)
  })
  default = null

  validation {
    condition     = var.eks_cluster == null || can(regex("^[a-z][a-z0-9]{0,9}$", var.eks_cluster.key))
    error_message = "eks_cluster.key는 소문자로 시작하는 소문자·숫자 10자 이하여야 합니다."
  }
  validation {
    condition     = var.eks_cluster == null || can(regex("^1\\.[0-9]{2}$", var.eks_cluster.kubernetes_version))
    error_message = "eks_cluster.kubernetes_version은 1.xx 형식이어야 합니다 (예: 1.37)."
  }
  validation {
    condition     = var.eks_cluster == null || can(regex("^[a-z][a-z0-9]{0,9}$", var.eks_cluster.control_plane_node_group))
    error_message = "eks_cluster.control_plane_node_group은 노드그룹 이름 형식(소문자로 시작, 소문자·숫자 10자 이하)이어야 합니다."
  }
  validation {
    condition = var.eks_cluster == null || alltrue([
      for v in [var.eks_cluster.vpc_cni_version, var.eks_cluster.kube_proxy_version, var.eks_cluster.pod_identity_agent_version] :
      v == null || can(regex("^v[0-9]+\\.[0-9]+\\.[0-9]+-eksbuild\\.[0-9]+$", coalesce(v, "x")))
    ])
    error_message = "eks_cluster의 addon 버전은 vX.Y.Z-eksbuild.N 형식이거나 비워야 합니다."
  }
}

# ── eksadm (EKS 관리 서버, 2026-12-04 03-compute에서 이동) ───────
variable "eksadm" {
  description = <<-EOT
    EKS 관리 서버 (deployment/ec2-eksadm). 클러스터와 함께 만듦 (EC2 단계 없이 EKS만 만들 수 있게). 클러스터를 만들 때만 생성
      서브넷: routable. 01-network 태그 Use-eksadm 서브넷 → 없으면 Use-ec2 서브넷 (둘 다 없으면 plan 에러)
      클러스터 SG에 이 서버 SG → API 443 허용, 이 서버 역할을 클러스터 관리자로 등록, kubeconfig는 05-eks-node가 만듦
      enabled = false면 만들지 않음 (클러스터 API에 접속할 곳은 사이트가 따로 마련: 04-eks sg_rules.csv, admin_role_arns)
      EBS 자동 증설·주말 중지: 02-shared Lambda를 씀 (root_auto_grow·ebs_volumes[].auto_grow·weekend_stop_enable, 기본 꺼짐)
      내부망 연결이 주 용도라 routable 서브넷만 씀 (EKS 대역 안 씀)
  EOT
  type = object({
    enabled          = optional(bool, true)
    ami              = optional(string) # (켜면 필수) 커스텀 이미지 AMI ID
    instance_type    = optional(string, "t3.small")
    root_volume_size = optional(number, 30)
    root_auto_grow   = optional(object({ max_size = number, threshold = optional(number, 80), increase_percent = optional(number, 20), min_increase = optional(number, 10) })) # 루트 볼륨 자동 증설 (null이면 끔. 02-shared ebs_auto_grow.enabled 필요)
    backup_plans     = optional(list(string), [])                                                                                                                              # AWS Backup 플랜 목록 (02-shared)
    key_pair_name    = optional(string)                                                                                                                                        # 미리 만든 key pair 이름 (null이면 Session Manager로만 접속)
    project_access   = optional(bool)                                                                                                                                          # 필수 협의값: 프로젝트 수행자(project_adm, project_dev)가 이 서버에 SSH로 접근하는지. 비우면 plan에서 막힘

    ebs_volumes         = optional(list(object({ device_name = string, volume_size = number, volume_type = optional(string, "gp3"), mount_point = optional(string), fs_type = optional(string, "xfs"), mount_options = optional(string, "defaults,nofail"), auto_grow = optional(object({ max_size = number, threshold = optional(number, 80), increase_percent = optional(number, 20), min_increase = optional(number, 10) })) })), []) # 데이터 디스크 (예: [{ device_name = "/dev/sdf", volume_size = 100, mount_point = "/data" }]). auto_grow는 02-shared Lambda 필요
    weekend_stop_enable = optional(bool, false)                                                                                                                                                                                                                                                                                                                                                                                          # 주말 중지 대상 (태그 WEEKEND_STOP_ENABLE. 02-shared ec2_weekend_stop.enabled일 때 동작)

    # 설치할 도구 (kubectl, helm, k9s, docker, awscli 중 넣은 것만). 파일은 00-bootstrap 도구 버킷 (deployment/ec2-eksadm/README.md)
    tools            = optional(map(object({ version = string, sha256 = string })), {})
    docker_data_root = optional(string)           # docker 데이터 위치 (null이면 /var/lib/docker)
    packages         = optional(list(string), []) # OS 패키지로 설치할 도구 (git). AL2023은 폐쇄망에서도 OS 저장소(S3) 사용
  })
  default = {}

  validation {
    condition     = var.eksadm.ami == null || can(regex("^ami-[0-9a-f]{8,17}$", coalesce(var.eksadm.ami, "x")))
    error_message = "eksadm.ami는 AMI ID(ami-로 시작) 형식이어야 합니다. 커스텀 이미지는 이 계정·리전에 공유된 AMI ID를 넣습니다."
  }
  validation {
    condition     = alltrue([for k in keys(var.eksadm.tools) : contains(["kubectl", "helm", "k9s", "docker", "awscli"], k)])
    error_message = "eksadm.tools에 쓸 수 있는 도구는 kubectl, helm, k9s, docker, awscli입니다 (git은 eksadm.packages)."
  }
}

variable "ssh_port" {
  description = "SSH 포트 (사이트 전체 하나, 03-compute ssh_port와 같은 값). EKS 관리 서버를 처음 만들 때 user_data로 sshd 포트를 바꿈. SG CSV 포트 칸의 ssh"
  type        = number
  default     = 22

  validation {
    condition     = var.ssh_port == 22 || (var.ssh_port >= 1024 && var.ssh_port <= 65535)
    error_message = "ssh_port는 22 또는 1024~65535여야 합니다 (잘 알려진 포트와 겹치지 않게)."
  }
}
