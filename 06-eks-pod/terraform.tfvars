############################################################
# 06-eks-pod (관리용 Pod) — 사이트: simple (예시 값. 실제 값으로 바꿔서 사용)
#   기반 구성요소는 모두 선택형(기본 꺼짐). 켠 구성요소의 이미지·차트를 image_registry에 먼저 반입 (README 4장, output images)
#
# 실행 위치: EKS API가 private 전용이라 VPC 안(eksadm)에서 실행 (README "실행 위치")
# 배포 순서: 04-eks → 05-eks-node → 06-eks-pod
############################################################
site        = "simple"
environment = "dev"
region      = "ap-northeast-2"
common_tags = {}

# true면 04-eks·05-eks-node 계약을 읽고 클러스터 접속을 확인 (plan 때 API 서버 버전 조회)
eks_pod_enabled = false

# 토큰용 assume 역할. 실행 주체가 클러스터 관리자가 아닐 때만 (eksadm에서 실행하면 비워 둠)
eks_exec_role_arn = null

# ── 이미지·차트 (README 4장) ────────────────────────────────
# 경로 규칙: <image_registry>/ecr-public/eks/aws-load-balancer-controller:v3.7.1, 차트 <image_registry>/charts/aws-load-balancer-controller:3.7.1
# 같은 계정·리전 ECR이면 plan 때 있는지 확인하고 없으면 막음
image_registry = null  # 예: "<계정>.dkr.ecr.ap-northeast-2.amazonaws.com/<접두어>"
chart_source   = "oci" # oci: ECR OCI / local: 06-eks-pod/charts/<차트>-<버전>.tgz

# ── 기반 구성요소 (LB Controller는 필수, 나머지는 선택형·기본 꺼짐) ─
storage_classes = {
  gp3 = { enabled = false } # 기본 StorageClass gp3 (ebs 키 암호화). 05-eks-node aws-ebs-csi-driver 필요
  efs = { enabled = false } # EFS 동적 프로비저닝. 02-efs 파일 시스템 + aws-efs-csi-driver 필요 (여러 개면 file_system = "<02-efs 키>")
}

lb_controller = {
  # 필수 (06을 켜면 항상 설치): AWS Load Balancer Controller + IngressClass alb (Pod Identity 역할 <np>-role-podlbc-01)
  # chart_version = "3.7.1"
  # image_tag     = "v3.7.1"
}

priority_classes = { enabled = false } # iac-platform(06 구성요소), iac-service-high(07 앱 선택)

pod_security = {
  enabled = false # namespace Pod Security 라벨 (enforce baseline, warn restricted). 07-eks-app namespace도 같은 값
  # namespaces = ["<이미 있는 namespace>"]
}

# ── 노드 확장 (택1, 기본 없음) ─────────────────────────────
# "cluster-autoscaler": 05 노드그룹을 min~max 안에서 조정 (폐쇄망 endpoint autoscaling 필요)
# "karpenter"        : svc 노드를 Karpenter가 띄움 (mgmt 노드그룹 필요, 폐쇄망 endpoint sqs·ssm 필요)
node_autoscaler = null
cluster_autoscaler = {
  # chart_version = "9.61.0"
  # image_tag     = "v1.37.0" # 클러스터 버전과 minor가 같아야 함
}
karpenter = {
  # chart_version = "1.15.4"
  # image_tag     = "1.15.4"
  # slot          = "svc1"              # 04-eks 칸 (svc1~3)
  # ami_alias     = "al2023@v20261120"  # 없으면 같은 칸 05 노드그룹 AMI·release_version을 따름
  # limits        = { cpu = 100, memory = "400Gi" }
  # taints        = [{ key = "dedicated", value = "batch", effect = "NoSchedule" }]
}

# ── L7 입구 Istio (선택형, 기본 꺼짐. 기본 L7 입구는 ALB = lb_controller) ──
# sidecar + istio-cni, istiod는 mgmt 노드, gateway는 svc 노드 + 앞단 NLB <np>-nlb-istio-01 (lb_controller가 만듦)
# 켜면 07-eks-app Ingress는 IngressClass istio로 gateway를 지나고, 07 namespace에 sidecar 주입 라벨이 붙음
istio = {
  enabled = false
  # version     = "1.32.1"                  # 차트·이미지 같은 버전 (지원 Kubernetes 1.33~1.37)
  # strict_mtls = false                     # true: 메시 전체 mTLS STRICT
  # gateway     = { scheme = "internal" }   # internet-facing은 공인망 사이트만
}

# ── 운영: Kyverno (선택형, 기본 꺼짐) ──────────────────────
# 엔진(mgmt) + 기본 정책 ValidatingPolicy: restrict-registries, disallow-latest-tag, require-resources
# 처음엔 Audit(리포트만: kubectl get policyreport -A)으로 보고, 위반이 정리되면 Enforce
kyverno = {
  enabled = false
  # action             = "Audit"   # Audit | Enforce
  # policies           = ["restrict-registries", "disallow-latest-tag", "require-resources"]
  # allowed_registries = []        # image_registry 말고 더 허용할 레지스트리
  # exclude_namespaces = []        # 시스템·addon namespace는 코드가 기본 제외
}

# ── 운영: KEDA (선택형, 기본 꺼짐) ─────────────────────────
# 엔진만 설치 (mgmt). ScaledObject·TriggerAuthentication은 앱과 함께 CI/CD가 올림
# aws_scalers를 고르면 operator Pod Identity 역할 <np>-role-podkeda-01 (읽기만), 폐쇄망은 그 endpoint 필요
keda = {
  enabled = false
  # aws_scalers = []   # sqs(endpoint sqs), cloudwatch(monitoring), dynamodb(gateway dynamodb), kinesis(kinesis-streams)
}
