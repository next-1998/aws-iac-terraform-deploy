############################################################
# 사이트 / 태그
############################################################
variable "site" {
  description = "사이트 이름 (tfvars). Stack 태그, 리소스 이름 접두어"
  type        = string
}

variable "common_tags" {
  description = "tfvars에서 정의하는 사이트 공통 태그"
  type        = map(string)
  default     = {}
}

variable "vpc_name" {
  description = "VPC 이름 (VpcName 태그 값)"
  type        = string
}

############################################################
# 배치 규칙 버전 (layout.tf 상단 설명 참고)
############################################################
variable "layout_version" {
  description = "대역 배치 규칙 버전. 사이트를 처음 만들 때 정하고 이후 변경 금지"
  type        = string
  default     = "v1"
}

############################################################
# VPC 대역
#
# role
#   routable : 사내망과 통신할 수 있는 대역 (네트워크팀 할당).
#              첫 번째 항목은 반드시 routable이고 VPC primary가 됩니다.
#              표준 배치(AZ 분할, 서브넷)는 첫 번째 routable 대역으로만 계산합니다.
#              두 번째 이후 routable 대역은 확장용입니다 (수동 서브넷).
#   internal : VPC 안에서만 쓰는 대역. 100.64.0.0/16만 허용.
#              EKS·DB·EFS·캐시·EC2 자동 서브넷(내부 대역 고정 칸)을 쓰려면 이 대역을 넣습니다.
#
# 주의
#   - 첫 번째 대역은 바꿀 수 없습니다 (AWS VPC primary).
#   - 대역은 CIDR 값으로 구분하므로 목록 순서를 바꿔도 기존 연결은 유지됩니다.
#   - 추가 routable 대역은 첫 대역과 같은 사설 범위여야 합니다 (예: 10.x에 172.16.x 추가 불가, AWS 제한).
#   - VPC 하나에 붙일 수 있는 대역은 기본 5개입니다 (AWS 한도, 증가 요청 가능).
#   - 새 대역을 추가하면 중앙 네트워크 쪽에 TGW 라우트 추가를 요청해야 사내망과 통신됩니다.
############################################################
variable "vpc_cidrs" {
  description = "VPC 대역 목록. 첫 번째는 routable (VPC primary)"
  type = list(object({
    cidr = string
    role = string
  }))

  validation {
    condition     = length(var.vpc_cidrs) >= 1
    error_message = "vpc_cidrs에 routable 대역이 최소 1개 있어야 합니다."
  }
  validation {
    condition     = alltrue([for c in var.vpc_cidrs : contains(["routable", "internal"], c.role)])
    error_message = "role은 routable 또는 internal이어야 합니다."
  }
  validation {
    condition     = var.vpc_cidrs[0].role == "routable"
    error_message = "첫 번째 대역은 routable이어야 합니다 (VPC primary)."
  }
  validation {
    condition     = alltrue([for c in var.vpc_cidrs : c.cidr == "100.64.0.0/16" if c.role == "internal"])
    error_message = "internal 대역은 100.64.0.0/16만 사용할 수 있습니다."
  }
  validation {
    condition     = alltrue([for c in var.vpc_cidrs : can(cidrhost(c.cidr, 0))])
    error_message = "cidr 형식이 올바르지 않습니다."
  }
  validation {
    condition     = length(distinct([for c in var.vpc_cidrs : c.cidr])) == length(var.vpc_cidrs)
    error_message = "같은 대역이 중복으로 들어 있습니다."
  }
}

############################################################
# AZ (제약 사항은 사이트 tfvars 주석 참고)
############################################################
variable "az_count" {
  description = "사용할 AZ 개수 (1~4). 리전의 AZ 목록에서 앞에서부터 순서대로 사용. 1개면 ALB, RDS, EKS를 만들 수 없음"
  type        = number
  default     = 2

  validation {
    condition     = contains([1, 2, 3, 4], var.az_count)
    error_message = "az_count는 1, 2, 3, 4 중 하나여야 합니다."
  }
}

############################################################
# public (선택, 기본값 끔)
#   켜면: public 서브넷 + IGW + public NAT, 외부용 ALB 허용
#   끄면: 인터넷을 쓰지 않음. VPC 어디에도 0.0.0.0/0 경로가 없음 (사내망 경로만)
#         AWS 서비스는 VPC endpoint로만 접근하므로 필요한 endpoint를 빠뜨리지 마세요.
############################################################
variable "enable_public" {
  description = "public 서브넷, IGW, public NAT 생성 여부"
  type        = bool
  default     = false
}

variable "nat_per_az" {
  description = "NAT GW를 AZ마다 만들지 여부. true(기본값): AZ마다, false: 첫 번째 AZ에 1개 (비용 절감, 그 AZ 장애 시 외부 통신 중단)"
  type        = bool
  default     = true
}

############################################################
# 사내망 연결 (서비스 계정: 이미 있는 TGW에 연결만 함)
#   TGW 생성, RAM 공유 수락, attachment 승인, TGW 라우트 테이블은 중앙 네트워크 계정 담당 (README 사전 요청 사항)
############################################################
variable "tgw_id" {
  description = "연결할 기존 Transit Gateway ID. null이면 TGW 연결 안 함"
  type        = string
  default     = null
}

variable "corp_cidrs" {
  description = "TGW로 보낼 사내망 목적지 CIDR 목록"
  type        = list(string)
  default     = []
}

variable "peerings" {
  description = "이미 만들어진 VPC peering 연결. 키: 이름, 값: peering ID와 상대 대역"
  type = map(object({
    peering_connection_id = string
    cidrs                 = list(string)
  }))
  default = {}
}

############################################################
# prefix list (종류 고정 없음. 필요한 것만 추가)
#   SG 규칙에서 IP를 직접 넣지 않고 prefix list 이름으로 참조합니다.
#   주의: 참조하는 SG 규칙 하나가 max_entries 개수만큼 SG 규칙 한도(기본 60)를 씁니다.
#   description은 영문만 (AWS 제한)
############################################################
variable "prefix_lists" {
  description = "prefix list (tfvars로 넣을 때. 보통은 src/prefix_lists.csv 사용, 둘 다 넣으면 plan에서 막힘). 예: { access_ctl = { max_entries = 5, entries = { \"10.0.0.10/32\" = \"server-access-control\" } } }"
  type = map(object({
    max_entries = number
    entries     = map(string)
  }))
  default = {}

  validation {
    condition     = alltrue([for k, v in var.prefix_lists : length(v.entries) <= v.max_entries])
    error_message = "prefix list 항목 수가 max_entries보다 많습니다."
  }
  validation {
    condition     = alltrue([for k, v in var.prefix_lists : can(regex("^[a-z0-9_]+$", k))])
    error_message = "prefix list 이름은 소문자, 숫자, '_'만 쓸 수 있습니다."
  }
}

############################################################
# 수동 서브넷 (예비 공간 또는 추가 routable 대역에만)
#   서브넷 생성은 purpose에 해당하는 <유형>-common이 담당합니다.
############################################################
variable "manual_subnets" {
  description = "sizing 출력의 spare 또는 추가 routable 대역에 직접 넣는 서브넷"
  type = list(object({
    name    = string
    az      = string
    cidr    = string
    purpose = string
  }))
  default = []

  validation {
    condition     = alltrue([for s in var.manual_subnets : can(cidrhost(s.cidr, 0)) && tonumber(split("/", s.cidr)[1]) <= 28])
    error_message = "manual_subnets의 cidr 형식이 올바르지 않거나 /28보다 작습니다 (AWS 최소 /28)."
  }
  validation {
    condition     = length(distinct([for s in var.manual_subnets : s.name])) == length(var.manual_subnets)
    error_message = "manual_subnets의 name이 중복됩니다."
  }
}

############################################################
# VPC endpoint (모든 유형이 같이 쓰는 endpoint를 여기서 만듭니다)
############################################################
variable "interface_endpoints" {
  description = "인터페이스 endpoint 서비스 이름 (예: ssm, ssmmessages, ec2messages, ecr.api, ecr.dkr, sts, logs)"
  type        = list(string)
  default     = []
}

variable "vpce_reserved_ips" {
  description = <<-EOT
    vpce 서브넷에서 interface endpoint 말고 다른 단계가 쓸 IP 수 (AZ마다). 용량 검사에 더함
      03-opensearch를 쓰면 1 (OpenSearch Serverless VPC endpoint가 vpce 서브넷에 ENI를 하나씩 둠)
  EOT
  type        = number
  default     = 0

  validation {
    condition     = var.vpce_reserved_ips >= 0 && floor(var.vpce_reserved_ips) == var.vpce_reserved_ips
    error_message = "vpce_reserved_ips는 0 이상의 정수여야 합니다."
  }
}

variable "gateway_endpoints" {
  description = "Gateway endpoint (s3, dynamodb). 라우트 테이블 연결은 각 <유형>-common이 합니다"
  type        = list(string)
  default     = []

  validation {
    condition     = alltrue([for s in var.gateway_endpoints : contains(["s3", "dynamodb"], s)])
    error_message = "gateway_endpoints는 s3, dynamodb만 가능합니다."
  }
}

variable "endpoint_skip_if_exists" {
  description = "같은 VPC에 다른 state(수동 생성 등)가 만든 같은 endpoint가 있으면 생성하지 않음"
  type        = bool
  default     = true
}

############################################################
# DNS
#   private 존: 항상 생성 (root_domain이 있을 때). 내부 레코드용, VPC에만 연결
#   public 존 : enable_public = true일 때만. 외부용 ALB 레코드
############################################################
variable "root_domain" {
  description = "상위 도메인. 값이 있으면 <site>.<root_domain> private 존을 만듦. enable_public이면 public 존도 만들고 계정의 public 상위 존(root_domain)에 NS 위임 (폐쇄망은 상위 존 불필요)"
  type        = string
  default     = ""
}

variable "resolver_rule_id" {
  description = "VPC에 연결할 Route53 Resolver Rule ID. null이면 연결하지 않음"
  type        = string
  default     = null
}

variable "resolver_inbound" {
  description = <<-EOT
    Route 53 Resolver inbound endpoint (선택, 기본 꺼짐): VPC 밖(DevOps GitLab Runner, 사내망)에서 이 VPC의 이름을 조회
      - EKS 비공개 API 주소(<해시>.gr7.<리전>.eks.amazonaws.com)는 EKS가 이 VPC에만 연결한 비공개 존에 있어 TGW만으로는 조회 안 됨
      - 사이트 비공개 존(<site>.<root_domain>)도 같이 조회됨
      위치: 태그 Use-rslvin 용도 지정 서브넷 (purpose_subnets use = ["rslvin"]) → 없으면 transit 서브넷. AZ마다 IP 1개, AZ 2개 이상 필요
            (routable 리소스는 태그로 서브넷을 고름. 그 서브넷에 사내망 → TGW 경로가 있어야 응답이 돌아감: 용도 지정·transit 서브넷은 01-network가 붙임)
      SG <접두어>-sg-rslvin-01: DNS 53 TCP·UDP ← allowed_cidrs (비우면 corp_cidrs + peering 대역)
      조회하는 쪽: 질의할 도메인을 이 IP들로 보내는 전달 규칙 (DevOps: cicd 01-network dns_forwards, 사내망: 사내 DNS 조건부 전달)
      비용: endpoint IP마다 시간당 과금 (AZ 2개 = 2개)
  EOT
  type = object({
    enabled       = optional(bool, false)
    allowed_cidrs = optional(list(string), [])
  })
  default  = {}
  nullable = false
}

############################################################
# VPC Flow Logs
############################################################
variable "enable_flow_logs" {
  description = "VPC Flow Logs 생성 여부"
  type        = bool
  default     = true
}

variable "flow_log_bucket_arn" {
  description = "Flow Logs를 보낼 S3 버킷 ARN (00-bootstrap 버킷 또는 중앙 로그 버킷). enable_flow_logs = true면 필수"
  type        = string
  default     = null
}

variable "protect_nat_eip" {
  description = "NAT EIP 삭제 보호 (단계 루트 operation_mode / deletion_protection.nat_eip)"
  type        = bool
  default     = false
}

variable "prefix_lists_csv" {
  description = "prefix list CSV 내용 (테스트용). null이면 src/prefix_lists.csv를 읽음"
  type        = string
  default     = null
}

variable "name_prefix" {
  description = "이름 앞부분 <회사>-<서비스>-<환경>-<리전 코드> (00-bootstrap naming). 이름: <name_prefix>-<유형>-<이름>-<순번>[-<AZ>]"
  type        = string
}

variable "subnet_cidrs" {
  description = <<-EOT
    서브넷 CIDR 직접 입력 (고객 네트워크 설계서 값). null(기본)이면 layout_version 배치 규칙으로 계산
      용도 → { AZ 끝 글자 → CIDR }. 넣으면 배치 규칙을 쓰지 않고 이 값만 씀 (manual_subnets 대신 여기에)
      01-network가 만드는 서브넷만: edge, vpce, transit (+ enable_public이면 public). 모두 필수
      ec2·db·efs 서브넷 CIDR은 그 서브넷을 만드는 단계의 tfvars에 (03-compute, 03-database, 02-efs). EKS 노드 서브넷은 purpose_subnets (use = eks-<노드그룹>) 또는 내부 대역 자동
      예) { edge = { a = "10.10.0.0/27", c = "10.10.0.32/27" }, vpce = { … }, transit = { … } }
    검사: VPC 대역(vpc_cidrs) 안, 서로·용도 지정 서브넷과 겹침 없음, 모든 AZ에 하나씩, 크기(/16~/28, edge는 ALB 때문에 /27 이상)
  EOT
  type        = map(map(string))
  default     = null

  validation {
    condition     = var.subnet_cidrs == null || alltrue(flatten([for p, m in coalesce(var.subnet_cidrs, {}) : [for s, c in m : can(cidrhost(c, 0)) && cidrsubnet(c, 0, 0) == c && tonumber(split("/", c)[1]) >= 16 && tonumber(split("/", c)[1]) <= 28]]))
    error_message = "subnet_cidrs의 CIDR 형식이 올바르지 않습니다 (네트워크 주소로 시작, /16~/28. 예: 10.10.0.0/27)."
  }
  validation {
    condition     = var.subnet_cidrs == null || alltrue([for p in keys(coalesce(var.subnet_cidrs, {})) : contains(["edge", "vpce", "transit", "public"], p)])
    error_message = "subnet_cidrs는 01-network가 만드는 서브넷(edge, vpce, transit, public)만 받습니다. ec2·db·efs 등은 그 서브넷을 만드는 단계의 tfvars에, 여러 종류가 함께 쓸 서브넷은 purpose_subnets에 넣으세요."
  }
}

variable "purpose_subnets" {
  description = <<-EOT
    용도 지정 서브넷 (선택): 여러 종류의 리소스가 함께 쓰는 서브넷을 01-network에서 미리 만듦
      이름 → { cidrs = { AZ 끝 글자 → CIDR }, use = [이 서브넷에 둘 종류] }
      use: ec2, ec2-<용도>, eksadm, db, efs, cache, alb, nlb, eks-<노드그룹>, ekscp, rslvin (Tier = private). 서브넷 태그 Use-<종류> = true. ec2·ec2-*·eksadm·eks-*가 있으면 NAT(enable_public)·S3 게이트웨이 경로도 붙임
           ec2-<용도>: 03-compute 그 용도 서버를 이 서브넷에 둠 (용도 이름은 servers.csv purpose, 소문자·숫자. 없으면 Use-ec2 서브넷)
           eksadm: 04-eks EKS 관리 서버를 이 서브넷에 둠 (없으면 Use-ec2 서브넷. EC2 단계 없이 EKS만 만들 때)
           eks-<노드그룹>: 05-eks-node 그 노드그룹을 이 서브넷에 둠 (EKS를 routable 대역에 둘 때. AZ마다 /23 이상 권장)
           ekscp: 04-eks EKS 컨트롤 플레인 ENI(API 서버 비공개 IP)를 이 서브넷에 둠. VPC 밖(GitLab Runner·사내망)에서 TGW로 EKS API에 붙을 때 필요
                  (내부 대역 100.64는 밖에서 닿지 않음). 빈 IP 6개 이상(권장 16개) → 전용 /28 권장 (layout v1이면 AZ 블록의 예비 .112/28)
           rslvin: Route 53 Resolver inbound endpoint(resolver_inbound)를 이 서브넷에 둠 (없으면 transit 서브넷)
      access: 이 서브넷에서 접근할 종류 (db, efs, cache) → 태그 Access-<종류> = true (DB·EFS가 SG 기본 허용에 넣음)
      그 종류를 받는 용도 지정 서브넷이 없으면 각 단계(03-database 등)가 자기 서브넷을 만듦
      라우팅: 사내망 → TGW, peering 대역 → peering (내부 대역 서브넷이면 둘 다 같은 AZ private NAT)
    예) { data = { cidrs = { a = "10.10.2.0/26", c = "10.10.2.64/26" }, use = ["db", "efs", "cache"] } }
      → <접두어>-sbn-data-01-a, -c
  EOT
  type = map(object({
    cidrs  = map(string)
    use    = list(string)
    access = optional(list(string), []) # 이 서브넷에서 접근할 종류 → 태그 Access-<종류> = true (EC2 서브넷이면 db, efs 등)
  }))
  default = {}

  validation {
    condition     = alltrue([for n, s in var.purpose_subnets : can(regex("^[a-z][a-z0-9]{0,11}$", n)) && !contains(["edge", "vpce", "transit", "public", "ec2", "db", "efs", "cache", "eks"], n)])
    error_message = "purpose_subnets 이름은 소문자로 시작하는 소문자·숫자 12자 이하이고, 용도 이름(edge, vpce, transit, public, ec2, db, efs, cache, eks)은 쓸 수 없습니다 (각 단계 서브넷 이름과 겹침)."
  }
  validation {
    condition     = alltrue([for n, s in var.purpose_subnets : length(s.use) > 0 && alltrue([for u in s.use : contains(["ec2", "eksadm", "ekscp", "rslvin", "db", "efs", "cache", "alb", "nlb"], u) || can(regex("^eks-[a-z][a-z0-9]{0,9}$", u)) || can(regex("^ec2-[a-z][a-z0-9]{0,19}$", u))]) && alltrue([for a in s.access : contains(["db", "efs", "cache"], a)])])
    error_message = "purpose_subnets의 use는 ec2, ec2-<용도>, eksadm, ekscp, rslvin, db, efs, cache, alb, nlb, eks-<노드그룹> 중 하나 이상이어야 하고, access는 db, efs, cache 중에서 고릅니다."
  }
  validation {
    condition     = alltrue(flatten([for n, s in var.purpose_subnets : [for k, c in s.cidrs : can(cidrhost(c, 0)) && cidrsubnet(c, 0, 0) == c && tonumber(split("/", c)[1]) >= 16 && tonumber(split("/", c)[1]) <= 28]]))
    error_message = "purpose_subnets의 CIDR 형식이 올바르지 않습니다 (네트워크 주소로 시작, /16~/28)."
  }
}

############################################################
# 접근자 목록 (prefix list): 사람별 접근을 목록으로 나눠 관리
#   여기 있는 목록은 항상 만들고(처음에는 항목 0개), DB·EFS·캐시 SG가 기본 규칙으로 허용합니다.
#   IP는 나중에 src/prefix_lists.csv(또는 prefix_lists)에 같은 이름으로 넣습니다. SG는 바꾸지 않아도 됨
#   operation = false인 목록은 운영 모드(operation_mode = "enable")에서 각 리소스 SG가 빼고,
#   리소스 단계를 다시 apply한 뒤에 이 목록에서 지우면 prefix list도 삭제됩니다 (참조 중이면 AWS가 삭제를 거부)
############################################################
variable "access_lists" {
  description = "접근자 목록 이름 → { max_entries(최대 IP 수, SG 한도를 이만큼 씀), operation(운영 모드에서도 유지) }"
  type = map(object({
    max_entries = optional(number, 5)
    operation   = optional(bool, true)
  }))
  default = {
    admin       = { max_entries = 5, operation = true }  # 관리자
    developer   = { max_entries = 5, operation = true }  # 개발자
    project_adm = { max_entries = 5, operation = false } # 프로젝트 수행 (운영 때 삭제)
    project_dev = { max_entries = 5, operation = false } # 프로젝트 개발자 (운영 때 삭제)
  }

  validation {
    condition     = alltrue([for k, v in var.access_lists : can(regex("^[a-z0-9_]+$", k)) && v.max_entries >= 1])
    error_message = "access_lists 이름은 소문자, 숫자, '_'만 쓰고 max_entries는 1 이상이어야 합니다."
  }
}

variable "environment" {
  description = "환경 (dev, stg, prd). CSV 파일 고르기: <이름>.<환경>.csv → 없으면 <이름>.csv. null이면 공통 파일만"
  type        = string
  default     = null
}
