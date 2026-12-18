############################################################
# 01-network — 사이트: simple (예시 값. 실제 값으로 바꿔서 사용)
#
# [구축 전 협의 항목]  (★ = 처음에 정하면 이후 변경 어려움)
#   항목                     협의 대상            값
#   ★ VPC routable 대역      고객 네트워크팀      vpc_cidrs (AZ 수에 맞는 크기)
#   ★ 서브넷 CIDR            고객 네트워크팀      subnet_cidrs (설계서가 있으면 직접 입력. 없으면 비우고 layout_version 규칙으로 계산)
#   ★ AZ 개수                고객 (가용성/비용)   az_count
#   ★ 인터넷 사용 여부       고객 보안팀          enable_public (기본 폐쇄망)
#     NAT 이중화             고객 (비용)          nat_per_az (enable_public일 때만)
#     사내망 연결            중앙 네트워크 계정   tgw_id, corp_cidrs (+ RAM 수락·attachment 승인 사전 요청)
#     VPC peering            상대 VPC 담당        peerings
#     접근 허용 대역         고객 보안팀          prefix_lists (서버 접근제어, 관리자 PC 등)
#     접근자 목록            고객 보안팀·PM       access_lists: admin(관리자), developer(개발자), project_adm(프로젝트 수행), project_dev(프로젝트 개발자) — project_* 는 운영 때 삭제. 처음에는 IP 0개, IP는 prefix_lists.csv에 같은 이름으로
#   ★ EKS 노드 위치          고객 (서비스 계획)   routable이면 purpose_subnets use = ["eks-<노드그룹>"] (AZ마다 /23 이상 권장), internal이면 vpc_cidrs에 100.64.0.0/16 (04-eks가 자동 칸)
#     EC2 서버 위치          고객 네트워크팀      routable. purpose_subnets use = ["ec2"] (모든 EC2), 용도별로 나누면 use = ["ec2-<용도>"] (03-compute servers.csv purpose, 없으면 ec2)
#     EKS 관리 서버 위치     고객 네트워크팀      routable. purpose_subnets use = ["eksadm"] (04-eks eksadm). 없으면 use = ["ec2"] 서브넷을 씀
#     사용할 AWS 서비스      고객 (폐쇄망 필수)   interface_endpoints, gateway_endpoints
#     도메인                 고객 DNS 담당        root_domain, resolver_rule_id (+ Resolver inbound 사전 요청)
#     로그 보관 위치         고객 보안팀          enable_flow_logs, central_log_bucket_arn
#     비용·관리 태그         고객 (회계/운영)     common_tags
############################################################
site        = "simple"
environment = "dev"
region      = "ap-northeast-2"

common_tags = {
  # Owner      = "platform-team"
  # CostCenter = "cc-1234"
}

# ── 배치 규칙 버전 ─────────────────────────────────────────────
# 사이트를 처음 만들 때 정하고 이후 변경 금지 (바꾸면 서브넷이 다시 만들어짐)
layout_version = "v1"

# ── VPC 대역 ──────────────────────────────────────────────────
# 첫 번째는 routable(네트워크팀 할당, VPC primary). AZ별로 균등 분배됩니다.
# 필요한 크기 (AZ 블록 /24 기준): AZ 1개 /24, 2개 /23, 3~4개 /22
# internal(100.64.0.0/16): VPC 안에서만 쓰는 대역. EKS·DB·EFS·캐시·EC2 자동 서브넷(내부 대역 고정 칸)에 필요
vpc_cidrs = [
  { cidr = "10.227.0.0/23", role = "routable" }, # ← 네트워크팀 할당 값으로 변경
]

# ── AZ 개수 ───────────────────────────────────────────────────
# 리전의 AZ 목록(일반 AZ만, 이름순)에서 앞에서부터 az_count개를 순서대로 사용합니다.
#   예) 서울 2 → a, b / 3 → a, b, c     도쿄 2 → a, c (도쿄는 b가 없음)
# 제약 사항
#   - 1 ~ 4만 가능하고, 리전의 사용 가능한 AZ 수보다 클 수 없습니다.
#   - 1이면 ALB, RDS, EKS를 만들 수 없습니다 (AWS 규칙상 AZ 2개 이상 필요). 개발·테스트용.
#   - 사이트를 처음 만들 때 정하고 이후에는 바꾸지 않습니다.
#     바꾸면 대역 분할이 달라져 서브넷과 그 안의 서버가 다시 만들어집니다.
#   - 3이면 대역을 4등분해서 4번째 칸은 예비로 남깁니다.
#   - 서울의 b(ap-northeast-2b)는 일부 인스턴스 타입을 지원하지 않을 수 있습니다.
az_count = 2

# ── 인터넷 (public) ───────────────────────────────────────────
# false(기본값): 인터넷을 쓰지 않음. 0.0.0.0/0 경로 없음. AWS 서비스는 VPC endpoint로만 접근
# true         : public 서브넷 + IGW + public NAT 생성, 외부용 ALB 허용
enable_public = false
nat_per_az    = true # true: AZ마다 NAT / false: 첫 번째 AZ에 1개 (비용 절감)

# ── 사내망 연결 (기존 TGW에 attach만 함) ───────────────────────
# 사전 요청: TGW RAM 공유 자동 수락, attachment 자동 승인, TGW 라우트 테이블 연결·전파 (중앙 네트워크 계정)
tgw_id = "tgw-036be97ccc70d1499"
corp_cidrs = [
  "10.177.160.0/19",
  "10.222.0.0/15",
  "165.186.175.0/24",
  "10.227.0.0/17",
  "156.147.0.0/16",
  "10.185.66.0/24",
  "10.233.0.0/17",
  # "100.0.0.0/8" 는 제외: internal(100.64)은 VPC 안에서만 사용 (네트워크팀 확인 필요)
]
peerings = {}

# ── prefix list (필요한 것만 추가, description은 영문) ────────
# SG 규칙에서 IP 대신 이름으로 참조합니다 (sg_rules.csv의 source = pl:<이름>). max_entries만큼 SG 규칙 한도를 씁니다.
# 기본은 CSV로 넣습니다: deployment/network-base/src/prefix_lists.csv (예제: src/prefix_lists.example.csv)
#   열: list,no,cidr,description,max_entries,memo  (no = 목록별 순번, max_entries는 목록의 한 행에만 넣어도 됨, 비우면 10)
# CSV 대신 여기(tfvars)에 넣어도 됩니다. 둘 다 넣으면 plan에서 막힙니다 (둘 중 하나만).
prefix_lists = {
  # access_ctl = { max_entries = 5, entries = { "10.185.66.10/32" = "server-access-control" } }
  # admin      = { max_entries = 10, entries = { "10.185.66.0/24" = "admin-pc" } }
  # corp       = { max_entries = 10, entries = { "10.0.0.0/8" = "corp-network" } }
  # corp_proxy = { max_entries = 2, entries = { "10.185.1.10/32" = "corp-proxy" } }
  # (deployment/ec2-*/src/sg_rules.example.csv 예제가 이 이름들을 씁니다)
}

# ── 접근자 목록 (prefix list, 사람별 접근) ─────────────────────
# 항상 만들고 처음에는 IP 0개. DB·EFS·캐시마다 접근자 SG를 따로 만들어 이 목록들을 허용 (IP를 넣어도 SG는 그대로)
# IP는 deployment/network-base/src/prefix_lists.csv에 같은 이름(admin, developer, project_adm, project_dev)으로 넣음
# operation = false 목록(project_adm, project_dev)은 운영 모드(operation_mode = "enable")에서 각 리소스 SG가 뺌
#   → 리소스 단계(02-efs, 03-database, 03-cache)를 다시 apply한 뒤 여기서 지우면 prefix list도 삭제 (참조 중이면 AWS가 거부)
# max_entries만큼 SG 규칙 한도(60)를 씀 (IP가 0개여도): 네 목록 x 5 = 접근자 SG(리소스마다 따로, <접두어>-sg-<리소스>acc-01)마다 20
access_lists = {
  admin       = { max_entries = 5, operation = true }  # 관리자
  developer   = { max_entries = 5, operation = true }  # 개발자
  project_adm = { max_entries = 5, operation = false } # 프로젝트 수행 (운영 때 삭제)
  project_dev = { max_entries = 5, operation = false } # 프로젝트 개발자 (운영 때 삭제)
}

# ── EKS 서브넷 ────────────────────────────────────────────────
# 01-network에서 정하지 않음. 04-eks가 노드그룹마다: 태그 Use-eks-<노드그룹> 서브넷(purpose_subnets use = ["eks-<노드그룹>"]) → 없으면 내부 대역 EKS 칸 (vpc_cidrs에 internal 필요)

# ── 서브넷 CIDR (VPC 대역은 여기, 서브넷 CIDR은 그 서브넷을 만드는 단계가 각자) ──
# subnet_cidrs: 01-network가 만드는 서브넷(edge, vpce, transit, public)만. null(기본)이면 layout_version 규칙으로 계산
#   (규칙 계산은 AZ 블록 /24 이상 필요: AZ 2개면 /23). 고객 설계서가 있으면 AZ 끝 글자 → CIDR로 그대로
#   ec2 = 03-compute ec2_subnet_cidrs, db = 03-database db_subnet_cidrs, efs = 02-efs (각 단계 tfvars). EKS는 purpose_subnets 또는 내부 대역
#   대역이 모자라면 vpc_cidrs에 secondary 추가 (VPC 안에서만 쓰는 리소스는 100.64.0.0/16 internal)
subnet_cidrs = null
# subnet_cidrs = {
#   edge    = { a = "10.10.0.0/27",  c = "10.10.0.32/27" }
#   vpce    = { a = "10.10.0.64/28", c = "10.10.0.80/28" }
#   transit = { a = "10.10.0.96/28", c = "10.10.0.112/28" }
# }

# purpose_subnets: 용도 지정 서브넷 (선택). 서브넷마다 둘 리소스 종류(용도)를 지정 → 태그 Use-<용도> = true. 한 서브넷에 여러 용도 가능
#   각 리소스(DB, EFS, 캐시)는 배포할 때 자기 용도 태그가 있는 서브넷을 찾아 씀. 없으면 자기 서브넷을 만듦 (그 단계 tfvars CIDR)
#   이름 <접두어>-sbn-<이름>-01-<AZ>. 라우팅: 사내망 → TGW, peering (인터넷 경로 없음)
purpose_subnets = {}
# purpose_subnets = {
#   data = { cidrs = { a = "10.10.2.0/26", c = "10.10.2.64/26" }, use = ["db", "efs", "cache"] }
#   # EKS 컨트롤 플레인 (VPC 밖 GitLab Runner·사내망에서 TGW로 EKS API에 붙을 때. 04-eks가 태그 Use-ekscp로 고름). 빈 IP 6개 이상 → /28
#   #   layout v1(규칙 배치)이면 AZ 블록의 예비 .112/28 자리 권장
#   ekscp = { cidrs = { a = "10.10.0.112/28", c = "10.10.1.112/28" }, use = ["ekscp"] }
# }

# ── 수동 서브넷 (sizing 출력의 spare 또는 추가 routable 대역에만) ──
manual_subnets = []

# ── VPC endpoint ──────────────────────────────────────────────
# enable_public = false면 서버가 쓰는 AWS 서비스 endpoint를 반드시 넣어야 합니다.
#   EC2 (필수) : ssm, ssmmessages, ec2messages (접속), logs, monitoring (CloudWatch Agent 로그·지표) (+ s3, kms 필요 시)
#   EKS       : ecr.api, ecr.dkr, sts, ec2, logs, elasticloadbalancing, autoscaling (+ s3)
interface_endpoints = ["ssm", "ssmmessages", "ec2messages", "logs", "monitoring"]
gateway_endpoints   = ["s3"]
# vpce 서브넷에서 다른 단계가 쓸 IP (AZ마다). 03-opensearch(OpenSearch VPC endpoint)를 쓰면 1
#   interface endpoint 수 + 이 값이 vpce 서브넷 용량(/28 = 11, /27 = 27)을 넘으면 plan에서 막힘
vpce_reserved_ips = 0

# ── DNS ───────────────────────────────────────────────────────
# private 존 <site>.<root_domain>은 항상 생성. public 존은 enable_public일 때만
# 폐쇄망(기본)은 계정에 상위 존이 없어도 됩니다. enable_public이면 같은 계정에 public 존 root_domain이 있어야 NS 위임
# 사내망에서 private 존을 조회하려면 중앙 쪽 Resolver inbound 설정이 필요합니다.
root_domain      = "daytona-platform.com"
resolver_rule_id = "rslvr-rr-bde3158ecb3342eba"

# Resolver inbound (선택, 기본 꺼짐): VPC 밖(DevOps GitLab Runner, 사내망)에서 EKS 비공개 API 주소·private 존을 조회하는 입구
#   위치: 태그 Use-rslvin 용도 지정 서브넷 → 없으면 transit. 허용 대역: allowed_cidrs (비우면 corp_cidrs + peering). AZ 2개 이상, IP마다 시간당 과금
#   계약 dns.resolver_inbound_ips → DevOps(cicd 01-network dns_forwards)·사내 DNS 조건부 전달 대상
resolver_inbound = { enabled = false }

# ── 로그 ──────────────────────────────────────────────────────
# central_log_bucket_arn = null(기본값)이면 00-bootstrap 로그 버킷 사용
enable_flow_logs = true
# central_log_bucket_arn = "arn:aws:s3:::central-logs-bucket"

# ── 운영 모드 (삭제 보호) ─────────────────────────────────────
# operation_mode = "enable" : 운영. 버킷·KMS 키·NAT EIP 삭제 불가, KMS 삭제 대기 30일, ALB 삭제 보호, EC2 볼륨은 서버 삭제 후에도 남김, RDS 삭제 보호(최종 스냅샷)·Multi-AZ, 백업 볼트 보존
# 그 외(null, 기본)         : 모두 삭제 가능 (테스트처럼 만들고 지우는 환경)
# 처음 배포할 때 정하고 바꾸지 않습니다 (바꾸면 버킷·KMS 키·EIP가 새로 만들어짐). 모든 단계에 같은 값을 넣습니다
operation_mode = null

# 항목별 선택 (비우면 operation_mode를 따름. true = 삭제 불가, false = 삭제 가능)
deletion_protection = {
  # buckets     = true # state·로그 버킷 (00-bootstrap)
  # kms_keys    = true # KMS 키 (00-bootstrap, 02-shared)
  # nat_eip     = true # NAT EIP (01-network)
  # alb         = true # ALB 삭제 보호 (03-compute)
  # ec2_volumes = true # 서버 삭제 후 EBS 볼륨 유지 (03-compute)
  # rds         = true # RDS 삭제 보호 + 삭제 시 최종 스냅샷 (03-database)
  # backups     = true # 백업 볼트 삭제 불가·남은 백업 보존 (02-shared)
}
