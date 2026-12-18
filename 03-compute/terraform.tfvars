############################################################
# 03-compute — 사이트: simple (예시 값. 실제 값으로 바꿔서 사용)
# 01-network, 02-shared를 먼저 apply해야 합니다 (Parameter Store 값을 읽음).
# 구성할 수 있는 항목을 모두 적어 두었습니다. 값이 기본값과 같은 항목은 지워도 동작은 같습니다.
#
# [구축 전 협의 항목]
#   항목                     협의 대상            값
#   ★ EC2 서브넷             고객 네트워크팀      용도마다 01-network Use-ec2-<용도> 태그 서브넷 → 없으면 Use-ec2 태그 서브넷(routable) → 없으면 내부 대역 자동. ec2_subnet_access (DB·EFS 접근 허용)
#     암호화 키 (CMK)        고객 보안팀          central_kms_key_arns (조직 중앙 CMK를 쓸지, 쓰면 용도별 키 ARN)
#   ★ 서버 목록              고객 (서비스 담당)   src/servers.csv (용도, AMI, 사양, AZ, 디스크), purposes.csv (ALB·자동 확장), volumes.csv
#     SG 규칙 (접근 경로)    고객 보안팀          src/sg_rules.csv (용도 서비스 포트·연동·ALB 허용 대역), 서버 관리 접근은 deployment/ec2-common/src/sg_rules.csv
#     서버 이미지 (AMI)      고객 보안/플랫폼     servers.csv ami (커스텀 이미지, 공유·암호화 키, 루트 볼륨 크기)
#     디스크 자동 증설       고객 운영팀          servers.csv root_auto_grow_max, volumes.csv auto_grow_max (상한), auto_grow (기준). Lambda는 02-shared
#     SSH 포트               고객 보안팀          ssh_port (사이트 전체 하나, 기본 22). 서버는 처음 만들 때 user_data로 적용, 이후 변경은 서버에서 직접. SG CSV 포트 칸에 ssh
#     수행사 접근 여부       고객 PM·보안팀       project_access (사이트 전체, 기본 false). true면 수행사 접근자 목록(project_adm, project_dev) SSH를 공통 SG에
#     서버 접속 키           고객 보안팀          servers.csv key_pair_name (사용 여부, 담당자가 만든 key pair 이름. pem 전달은 담당자. 기본은 Session Manager만)
#     ALB·포트·도메인·WAF    고객 (서비스 담당)   purposes.csv alb, alb_internal(외부용은 01-network enable_public), app_port, health_check_path, alb_record_name, waf_acl_arn
#     주말 중지 대상         고객 운영팀          servers.csv weekend_stop (시간·켜기는 02-shared ec2_weekend_stop)
#     접근 로그              고객 보안팀          ALB 접근·연결 로그는 항상 저장 (00-bootstrap 로그 버킷, 중앙화하면 central_log_bucket_arn)
#     로그 최종 보관 기간    고객 보안팀          00-bootstrap log_retention_days (S3, 기본 365일. CloudWatch는 14일)
#     삭제 보호 (운영 모드)  고객 운영팀          operation_mode, deletion_protection
############################################################

# ── 사이트 (모든 단계 같은 값) ────────────────────────────────
site        = "simple"         # 소문자·숫자·'-', 20자 이하. 리소스 이름 접두어, 태그, Parameter Store 경로
environment = "dev"            # dev | stg | prd (파이프라인은 ENV 값으로 덮어씀)
region      = "ap-northeast-2" # 기본 ap-northeast-2

# 사이트 공통 선택 태그 (Owner, CostCenter 등). 고정 태그 키는 넣을 수 없음
common_tags = {}

# ── EC2 서브넷 ────────────────────────────────────────────────
# 용도마다: 태그 Use-ec2-<용도> = true 서브넷이 모든 AZ에 있으면 그것 (01-network purpose_subnets use = ["ec2-<용도>"])
# 없으면 01-network에 태그 Use-ec2 = true (Tier = private) 서브넷이 AZ마다 있으면 그것 (routable. 경로·Access 태그는 01-network purpose_subnets)
# 없으면 자기 서브넷: 배치 규칙(v1) ec2 칸 → 없으면 내부 대역 고정 칸 (AZ당 /24). 둘 다 없으면 plan에서 막힘
# 자기 서브넷에서 접근할 종류 → 서브넷 태그 Access-<종류> = true. DB·EFS가 이 대역을 SG 기본 허용에 넣음
ec2_subnet_access = ["db", "efs"]

# ── 로그 ──────────────────────────────────────────────────────

# 중앙 로그 계정 버킷 ARN. null(기본)이면 이 계정의 00-bootstrap 로그 버킷
central_log_bucket_arn = null
# central_log_bucket_arn = "arn:aws:s3:::<중앙 로그 버킷>"

# ── EC2 서버 입력 (ec2_input) ─────────────────────────────────
# 서버는 엑셀 시트마다 CSV로 적습니다 (기본). 열 정의·예시는 src/README.md, src/*.example.csv
#   src/servers.csv   (필수) 서버 한 대 = 한 줄. 여기 적은 용도마다 SG·IAM 역할이 만들어짐 (헤더만 있으면 서버 없음)
#   src/purposes.csv  ALB·자동 확장이 필요한 용도만
#   src/volumes.csv   데이터 디스크
#   src/sg_rules.csv  용도 SG 규칙 (app 서비스 포트, acc 연동, alb 허용 대역). 서버 관리 접근(common)은 deployment/ec2-common/src/sg_rules.csv
#   src/policies.csv  용도 IAM 역할에 더할 정책
# 환경별 파일: servers.prd.csv가 있으면 prd에서 그 파일
ec2_input = "csv" # csv(기본) | tfvars

# tfvars로 넣을 때 (ec2_input = "tfvars"): 칸 이름은 CSV 열과 같음. 키는 구분용 (권장 <용도>-<no>)
# ec2_servers = {
#   "frontend-1" = { purpose = "frontend", no = 1, ami = "ami-0123456789abcdef0", instance_type = "t3.medium", az = "a" }
#   "frontend-2" = { purpose = "frontend", no = 2, ami = "ami-0123456789abcdef0", instance_type = "t3.medium", az = "c" }
# }
# ec2_purposes = { "frontend" = { purpose = "frontend", alb = true, app_port = 8080, autoscale_max = 4 } }
# ec2_volumes  = { "frontend-1-1" = { purpose = "frontend", server_no = 1, no = 1, device_name = "/dev/sdf", volume_size = 100, mount_point = "/data" } }
# ec2_sg_rules = { "frontend-app-1" = { purpose = "frontend", sg = "app", no = 1, direction = "egress", protocol = "tcp", from_port = 1521, to_port = 1521, source = "cidr:10.185.10.0/24", description = "to oracle" } }
# ec2_policies = { "frontend-1" = { purpose = "frontend", no = 1, policy_arn = "arn:aws:iam::111111111111:policy/read-app-bucket" } }

# 서버 이미지 (AMI): 보통 고객사 커스텀 이미지(골든 AMI). 이 계정·리전 기준 ID (다른 계정 이미지는 공유 필요, CMK 암호화면 키 공유)
#   이미지를 바꿔도 떠 있는 서버는 교체되지 않음. 바꾸려면 의도적으로:
#   terraform apply -replace='module.ec2_app["frontend"].module.ec2["1"].module.ec2.aws_instance.vm'  (주소는 plan으로 확인)

# ── 수행사 SSH (사이트 전체) ──────────────────────────────────
# true면 모든 EC2 공통 SG에 01-network 접근자 목록 project_adm·project_dev → ssh_port. 구축 기간에 켜고 운영 전환 때 끔
# 운영 모드(operation_mode = "enable")면 켜도 수행사 목록은 빠짐. 관리자·개발자 접근은 deployment/ec2-common/src/sg_rules.csv
project_access = false

# ── 서버 운영 값 (사이트 전체) ────────────────────────────────
log_retention_days        = 14   # Agent 로그 보관 (일). 장기 보관은 00-bootstrap S3
enable_cloudwatch_agent   = true # OS 로그·자동 확장·자동 증설 지표 (끄면 자동 확장·증설 동작 안 함)
cloudwatch_agent_schedule = null # 예: "rate(7 days)" (Agent 설정 다시 적용 주기)
sg_rule_limit             = 60   # SG 방향별 규칙 한도 (Service Quotas로 올렸으면 그 값)
# EBS 자동 증설 기준 (servers root_auto_grow_max, volumes auto_grow_max가 있는 디스크만. Lambda는 02-shared ebs_auto_grow.enabled)
#   사용률 > threshold% → 크기 + max(increase_percent%, min_increase GiB), 상한까지. 같은 볼륨은 6시간에 한 번 (AWS 제한)
auto_grow = { threshold = 80, increase_percent = 20, min_increase = 10 }

# ── SSH 포트 (사이트 전체) ─────────────────────────────────────
# 서버를 처음 만들 때 user_data로 sshd 포트를 바꿈 (SELinux 허용 포함). 이후 변경은 서버에서 직접 (Terraform은 기존 서버를 바꾸지 않음)
# 22면 아무것도 넣지 않음. 바꾸면 자동 확장 서버는 launch template이 바뀌어 순차 교체됨
# SG 규칙 CSV의 포트 칸에 ssh라고 쓰면 이 값 (예: common,1,ingress,tcp,ssh,ssh,pl:access_ctl,...)
ssh_port = 22

# ── 암호화 키 (CMK) ───────────────────────────────────────────
# EC2 볼륨은 계정 EBS 기본 키(00-bootstrap의 ebs)로 암호화되므로 이 단계에서 만드는 키는 없습니다.
# 같은 tfvars 값을 여러 단계가 같이 쓸 수 있도록 변수만 받습니다.
# 조직 중앙 계정의 CMK를 쓰면 용도별로 키 ARN을 넣습니다 (넣은 용도는 키를 만들지 않음).
#   - 용도: ebs, s3, logs (00-bootstrap) / sns (02-shared) / tfstate (00-bootstrap 분리 옵션) / rds, secrets, backup (추가 예정)
#   - alias가 아니라 키 ARN이어야 합니다 (다른 계정 alias는 쓸 수 없음). 이 단계와 같은 리전의 키여야 합니다
#   - 중앙 키 정책에 이 계정과 서비스 사용 권한이 있어야 합니다 (중앙 계정 사전 요청)
#   - 중앙 키 하나로 모든 용도를 쓰지 말고 용도별로 분리하세요
central_kms_key_arns = {
  # ebs  = "arn:aws:kms:ap-northeast-2:<중앙 계정>:key/<키 ID>"
  # s3   = "arn:aws:kms:ap-northeast-2:<중앙 계정>:key/<키 ID>"
  # logs = "arn:aws:kms:ap-northeast-2:<중앙 계정>:key/<키 ID>"
  # sns  = "arn:aws:kms:ap-northeast-2:<중앙 계정>:key/<키 ID>"
}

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
