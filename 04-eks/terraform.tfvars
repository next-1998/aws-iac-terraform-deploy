############################################################
# 04-eks (클러스터) — 사이트: simple (예시 값. 실제 값으로 바꿔서 사용)
#   노드그룹·addon·로그·OpenSearch는 05-eks-node
#
# [구축 전 협의 항목]  (★ = 처음에 정하면 이후 변경 어려움)
#   항목                     협의 대상            값
#   ★ Kubernetes 버전        고객 (서비스·운영)   eks_cluster.kubernetes_version (표준 지원 기간 확인. 올릴 때 한 번에 1단계)
#   ★ Service 대역           고객 네트워크팀      eks_cluster.service_ipv4_cidr (사내망·VPC 대역과 겹치면 안 됨, 바꾸면 클러스터 교체)
#   ★ 컨트롤 플레인 서브넷   고객 네트워크팀      01-network Use-eks-<control_plane_node_group> 태그 서브넷(routable)이 있으면 그것, 없으면 내부 대역 EKS mgmt 칸 (EKS 4칸은 이 단계가 만듦)
#     클러스터 관리자        고객 보안팀          eks_cluster.admin_role_arns (Terraform 실행 역할·EKS 관리 서버는 자동)
#     백업                   고객 운영팀          eks_cluster.backup_plans (AWS Backup: 클러스터 상태 + PV)
#     base addon 버전        고객 (서비스·운영)   eks_cluster.vpc_cni_version, kube_proxy_version, pod_identity_agent_version (비우면 EKS 기본 버전)
#     EKS 관리 서버·도구     고객 보안팀·운영팀   eksadm (클러스터와 함께 생성, 기본 켜짐): ami, project_access(필수), tools (kubectl = EKS ±1 minor. 파일 반입·업로드는 담당자), packages (git)
#   ★ EKS 관리 서버 서브넷   고객 네트워크팀      01-network Use-eksadm 태그 서브넷(routable) → 없으면 Use-ec2 서브넷. 둘 다 없으면 plan 에러
#     SSH 포트               고객 보안팀          ssh_port (사이트 전체, 03-compute와 같은 값)
#     암호화 키 (CMK)        고객 보안팀          central_kms_key_arns.eks (조직 중앙 키를 쓸지)
#     삭제 보호              고객 운영팀          operation_mode, deletion_protection.eks, deletion_protection.kms_keys
#
# 클러스터 설정은 이 파일(eks_cluster) 또는 src/cluster.csv 중 한 곳 (형식: src/cluster.example.csv, src/README.md)
# 배포 순서: 01-network(EKS endpoint 포함) → 02-shared → 04-eks (eksadm 포함, 03-compute 없어도 됨) → 05-eks-node
############################################################
site        = "simple"
environment = "dev"
region      = "ap-northeast-2"
common_tags = {}

# ── 클러스터 ──────────────────────────────────────────────────
# 이름 <접두어>-eks-<key>-01. API는 private만, 접속은 EKS 관리 서버(eksadm, 아래)에서 (kubeconfig는 05-eks-node가 만듦)
# 기본은 null(만들지 않음): 필요하면 주석을 풀어 쓰거나 src/cluster.csv에 한 줄
eks_cluster = null
# eks_cluster = {
#   key                = "main"
#   kubernetes_version = "1.37"
#   service_ipv4_cidr  = "172.20.0.0/16"
#   admin_role_arns    = []          # 콘솔 관리자 역할 ARN
#   backup_plans       = ["daily"]   # 02-shared 백업 플랜
#   # control_plane_node_group = "mgmt" # 컨트롤 플레인 서브넷 태그 Use-eks-<값> (05-eks-node mgmt 노드그룹 이름)
#   # vpc_cni_version = "v1.20.0-eksbuild.1" # base addon 버전 (비우면 EKS 기본 버전)
# }

# ── eksadm: EKS 관리 서버 (클러스터와 함께 생성) ───────────────
# 운영 도구를 00-bootstrap 도구 버킷에서 받아 설치 (SSM Agent가 받음, sha256 확인, 같은 버전이 이미 있으면 건너뜀)
#   파일 올리는 법·경로: deployment/ec2-eksadm/README.md "바이너리 업로드" (사이트는 보통 인터넷이 안 되므로 담당자가 직접 올림)
#   서브넷: 01-network Use-eksadm 태그 서브넷 → 없으면 Use-ec2 서브넷 (routable)
#   이 서버 SG에서만 EKS API(443)를 허용하고, 이 서버 역할을 클러스터 관리자로 등록. 06-eks-pod·07-eks-app Terraform 실행 위치
eksadm = {
  enabled          = true                    # 기본 켜짐 (끄면 클러스터 API 접속 경로를 사이트가 따로 마련)
  ami              = "ami-0eff555c11692fc96" # (필수) 커스텀 이미지 AMI ID
  instance_type    = "t3.small"              # 기본 t3.small (docker 빌드를 하면 더 크게)
  project_access   = false                   # (필수 협의값) 프로젝트 수행자가 이 서버에 SSH로 접근하는지
  root_volume_size = 30
  # 데이터 디스크 (서버를 만든 뒤 붙이고 SSM으로 포맷(처음만)·마운트·fstab 등록. 크기는 늘리기만 가능. 자동 증설 없음)
  ebs_volumes = [
    { device_name = "/dev/sdf", volume_size = 100, mount_point = "/data" },
  ]
  docker_data_root = "/data/docker" # docker 이미지·컨테이너를 데이터 디스크에 (기본 /var/lib/docker)
  # 자동 증설·주말 중지 (02-shared Lambda를 씀, 기본 꺼짐)
  #   데이터 디스크 auto_grow = { max_size = 300 } / root_auto_grow = { max_size = 100 } → 02-shared ebs_auto_grow.enabled = true 필요
  #   weekend_stop_enable = true → 02-shared ec2_weekend_stop.enabled일 때 동작
  packages = ["git"] # OS 패키지로 설치 (정적 바이너리가 없는 도구). AL2023은 폐쇄망에서도 됨
  tools = {
    # 넣은 것만 설치. version: x.y.z (v 없이), sha256: 버킷에 올린 파일의 값 (서버 아키텍처용)
    kubectl = { version = "1.37.3", sha256 = "0000000000000000000000000000000000000000000000000000000000000000" } # EKS 버전 ±1 minor
    helm    = { version = "3.22.1", sha256 = "0000000000000000000000000000000000000000000000000000000000000000" }
    k9s     = { version = "0.51.0", sha256 = "0000000000000000000000000000000000000000000000000000000000000000" }
    docker  = { version = "29.10.1", sha256 = "0000000000000000000000000000000000000000000000000000000000000000" } # docker.tgz
    awscli  = { version = "2.42.5", sha256 = "0000000000000000000000000000000000000000000000000000000000000000" }  # awscli.zip
  }
}

# SSH 포트 (사이트 전체, 03-compute와 같은 값). eksadm을 처음 만들 때 user_data로 sshd 포트를 바꿈
ssh_port = 22

kms_key_administrators = []
central_kms_key_arns   = {}
operation_mode         = null
