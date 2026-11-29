# ec2-eksadm

EKS 관리 서버(kubectl, helm)를 만듭니다. `ec2-webide`를 바탕으로 **ALB와 자동 확장을 뺀** 용도 폴더입니다. 서브넷과 공통 SG는 `ec2-common`의 것을 씁니다(EKS 서브넷이 아니라 일반 EC2 서브넷).

| 파일 | 리소스 |
|---|---|
| `ec2.tf` | 서버 1대 `<np>-ec2-eksadm-01-<az>` (공인 IP 없음, 루트 볼륨만). SG는 `[공통 SG, 개별 SG, 접근자 SG]` |
| `sg.tf` | 개별 SG `<np>-sg-eksadm-01`. 기본 규칙은 아웃바운드만 (VPC 대역, S3/DynamoDB gateway endpoint 443). 추가 규칙은 `src/sg_rules.csv` (`sg` 열: `app`) |
| `access_sg.tf` | 접근자 SG `<np>-sg-eksadmacc-01` (01-network 접근자 목록 → SSH 포트, `project_access`로 수행자 목록 포함 여부) |
| `iam.tf` | 역할 `<np>-role-eksadm-01`. 필수 정책(SSM, CloudWatch Agent) + `policies/eksadm.json.tftpl`: 도구 버킷 읽기(`kubectl/*`, `helm/*`만), s3 키 복호화(S3 경유만), `eks:DescribeCluster`, `eks:ListClusters` |
| `tools.tf` | SSM 연결 `<np>-ssa-eksadmtools-01` → `src/eks_tools.sh` (도구 설치) |
| `volumes.tf`, `autogrow.tf`, `logs.tf` | 데이터 볼륨, EBS 자동 증설, CloudWatch Agent 로그(messages, secure) — `ec2-webide`와 같음 |

## 도구 설치

```
00-bootstrap 도구 버킷 <np>-s3-tools-01
  kubectl/<버전>/linux-amd64/kubectl
  helm/<버전>/linux-amd64/helm          ─(S3 gateway endpoint)→  /usr/local/bin/kubectl, helm
```

1. 구축 담당자가 **직접** 받아서 도구 버킷에 올립니다 (사이트는 보통 인터넷이 안 되므로 서버가 직접 받지 않음). 아래 "바이너리 업로드"
2. 03-compute tfvars `eksadm.tools`에 버전과 sha256을 넣습니다.
3. apply → 스크립트가 받아서 sha256을 확인하고 설치합니다.
   - 같은 버전이 이미 PATH에 있으면(고객 보안 이미지에 포함 등) 건너뜀 (이때는 sha256을 보지 않음)
   - sha256이 다르거나 파일이 없으면 설치하지 않고 연결 상태가 **Failed** (콘솔: Systems Manager > State Manager > `<np>-ssa-eksadmtools-01`, 출력에 이유 표시)
   - 버전을 바꾸면 연결이 다시 실행되어 교체 (서버 재생성 없음)

- kubectl은 클러스터 버전과 minor ±1 안이어야 합니다. 클러스터를 업그레이드할 때 같이 올립니다.
- 서버 아키텍처(x86_64 → `linux-amd64`, Graviton → `linux-arm64`)는 스크립트가 확인합니다. sha256은 그 아키텍처 파일의 값을 넣습니다.
- AWS CLI v2가 이미지에 있어야 합니다 (Amazon Linux 2023 기본 포함).

### 바이너리 업로드 (구축 담당자)

| 도구 | 받는 곳 (인터넷 되는 PC) | 올릴 위치 |
|---|---|---|
| kubectl | `https://dl.k8s.io/release/v<버전>/bin/linux/amd64/kubectl` + 같은 주소 `.sha256` | `s3://<접두어>-s3-tools-01/kubectl/<버전>/linux-amd64/kubectl` |
| helm | `https://get.helm.sh/helm-v<버전>-linux-amd64.tar.gz` + `.sha256sum` | 압축을 풀어 **`linux-amd64/helm` 파일만** `s3://<접두어>-s3-tools-01/helm/<버전>/linux-amd64/helm` |

```bash
# 1) 인터넷 되는 PC에서 받기 + 공식 sha256 확인 (예: kubectl 1.33.4, helm 3.18.6)
curl -LO https://dl.k8s.io/release/v1.33.4/bin/linux/amd64/kubectl
curl -LO https://dl.k8s.io/release/v1.33.4/bin/linux/amd64/kubectl.sha256
echo "$(cat kubectl.sha256)  kubectl" | sha256sum -c -
curl -LO https://get.helm.sh/helm-v3.18.6-linux-amd64.tar.gz
curl -LO https://get.helm.sh/helm-v3.18.6-linux-amd64.tar.gz.sha256sum
sha256sum -c helm-v3.18.6-linux-amd64.tar.gz.sha256sum && tar xzf helm-v3.18.6-linux-amd64.tar.gz

# 2) 고객 반입 절차대로 파일을 옮긴 뒤 올리기 (AWS CLI 또는 S3 콘솔 > 업로드, 경로는 위 표와 정확히 같게)
aws s3 cp kubectl         s3://<접두어>-s3-tools-01/kubectl/1.33.4/linux-amd64/kubectl
aws s3 cp linux-amd64/helm s3://<접두어>-s3-tools-01/helm/3.18.6/linux-amd64/helm

# 3) tfvars에 넣을 sha256 (올린 파일 그대로의 값. helm은 tar.gz가 아니라 helm 파일)
sha256sum kubectl linux-amd64/helm
```

- Windows PC면 `certutil -hashfile kubectl SHA256` (소문자로 넣음)
- 고객 반입 검사(백신 등)를 거치면서 파일이 바뀌면 sha256이 달라져 설치가 Failed로 남습니다 → 올린 파일 기준 값을 넣습니다.
- Graviton 서버면 `amd64` 대신 `arm64` 파일·경로

## EKS와의 연결 (04-eks에서)

03-compute contract `/iac/<site>/03-compute/ec2`의 `eksadm`(instance_id, role_arn, sg_id)를 04-eks가 읽습니다.
- EKS API(443): 클러스터 SG에 이 서버 SG를 출발지로 허용
- 클러스터 권한: 이 서버 역할을 access entry로 클러스터 관리자 등록
- kubeconfig: 클러스터를 만든 뒤 이 서버에 `aws eks update-kubeconfig` 실행 (SSM 연결)
