# ec2-eksadm

EKS 관리 서버를 만듭니다. **bastion 역할을 겸합니다** (운영자가 접속해 kubectl·docker 등으로 작업하는 서버). 옛 `ec2-webide`를 바탕으로 **ALB와 자동 확장을 뺀** 용도 폴더입니다. **04-eks가 만듭니다** (아래 "EKS와의 연결"). 서브넷과 서버 접근 SG는 `deployment/eksadm-common`이 정합니다 (routable 서브넷: 태그 `Use-eksadm` → 없으면 `Use-ec2`).

| 파일 | 리소스 |
|---|---|
| `ec2.tf` | 서버 1대 `<np>-ec2-eksadm-01-<az>` (공인 IP 없음, 루트 볼륨만). SG는 `[공통 SG, 개별 SG, 접근자 SG]` |
| `sg.tf` | 개별 SG `<np>-sg-eksadm-01`. 기본 규칙은 아웃바운드만 (VPC 대역, S3/DynamoDB gateway endpoint 443). 추가 규칙은 `src/sg_rules.csv` (`sg` 열: `app`) |
| `access_sg.tf` | 접근자 SG `<np>-sg-eksadmacc-01` (01-network 접근자 목록 → SSH 포트, `project_access`로 수행자 목록 포함 여부) |
| `iam.tf` | 역할 `<np>-role-eksadm-01`. 필수 정책(SSM, CloudWatch Agent, **AdministratorAccess**: EKS 외 다른 리소스도 이 서버에서 관리하므로 가장 높은 권한) + `policies/eksadm.json.tftpl`(도구 버킷 읽기·복호화, EKS 조회: 관리자 권한을 줄이더라도 도구 설치가 되도록 남겨 둠) + 로그 그룹 생성 거부(EC2 공통) |
| `ec2.tf` IMDS | **hop limit 1**: 서버 안 컨테이너(docker)는 인스턴스 역할(관리자 권한) 자격 증명을 가져갈 수 없음. 컨테이너에서 AWS를 쓰려면 자격 증명을 따로 넘김 |
| `tools.tf` | SSM 문서 `<np>-ssd-eksadmtools-01` + 연결 `<np>-ssa-eksadmtools-01` → 도구 설치 (아래) |
| `volumes.tf`, `autogrow.tf`, `logs.tf` | 데이터 볼륨, EBS 자동 증설(02-shared Lambda), CloudWatch Agent 로그(messages, secure) — `ec2-app`과 같은 방식 |

## 도구 설치

| 도구 | 입력 | 가져오는 곳 | 설치 위치 |
|---|---|---|---|
| kubectl, helm, k9s | `tools` (버전, sha256) | 도구 버킷 (실행 파일 하나) | `/usr/local/bin/<도구>` |
| docker | `tools` | 도구 버킷 `docker.tgz` (정적 바이너리) | `/usr/local/bin` (dockerd, containerd, runc, docker …) + systemd `docker` 서비스 + `docker` 그룹. iptables가 없으면 OS 패키지 `iptables-nft` 설치 (docker 네트워크에 필요). `docker_data_root`로 데이터 위치 변경 |
| awscli | `tools` | 도구 버킷 `awscli.zip` (AWS CLI v2) | `/usr/local/aws-cli`, `/usr/local/bin/aws` (이미지의 다른 버전보다 앞) |
| git | `packages` | **OS 저장소** (dnf/yum/apt). 정적 바이너리가 없음 | OS 기본 위치. 버전은 OS 저장소 버전 |

```
SSM 문서 <np>-ssd-eksadmtools-01
  1) aws:downloadContent (도구마다) : SSM Agent가 도구 버킷에서 받음 → /var/tmp/iac-tools/<도구>/<버전>/
       instance role 권한 + S3 gateway endpoint. 서버에 AWS CLI가 없어도 됨 (awscli 자체도 이렇게 설치)
  2) aws:runShellScript : src/tools_install.sh
       OS 패키지(git) → 도구마다 [같은 버전 있으면 건너뜀 → sha256 확인 → 설치] → 받은 파일 삭제
```

- 같은 버전이 이미 있으면(고객 보안 이미지에 포함 등) 건너뜁니다 (이때는 sha256을 보지 않음). docker는 서비스가 돌고 있어야 건너뜀
- sha256이 다르거나 파일이 없으면 설치하지 않고 **Failed** (콘솔: Systems Manager > Run Command > 명령 기록 > `<np>-ssd-eksadmtools-01`, `install` 단계 출력에 이유)
  - 확인은 Run Command의 실행 결과로 합니다. State Manager 연결의 상태 요약은 실행이 끝나기 전에 이전 값(Success)을 보여 줄 수 있음
- 도구·버전·sha256을 바꾸면 문서가 바뀌어 다시 실행되고 교체됩니다 (서버 재생성 없음)
- docker 시작에 실패하면 서비스를 꺼 둡니다 (재시작 반복 방지). 원인을 고치고 다시 실행하면 켜짐
- **OS 저장소 (git, iptables)**: AL2023은 OS 저장소가 S3에 있어 폐쇄망에서도 S3 gateway endpoint로 설치됩니다. RHEL·Ubuntu 등은 고객 내부 저장소가 있어야 함 (없으면 Failed와 이유 표시)
- kubectl은 클러스터 버전과 minor ±1 안이어야 합니다. 클러스터를 업그레이드할 때 같이 올립니다.
- 서버 아키텍처(x86_64 → `linux-amd64`, Graviton → `linux-arm64`)는 AMI에서 확인합니다. sha256은 그 아키텍처 파일의 값을 넣습니다.
- 인터넷이 없으므로 docker는 외부 레지스트리에서 pull할 수 없습니다. 반입한 이미지 tar를 `docker load`하거나, 사내 레지스트리·ECR을 SG CSV와 endpoint로 엽니다.

### docker 권한·보안 설정

| 항목 | 설정 |
|---|---|
| 사용자 | **일반 사용자 모두 사용** (UID 1000 이상 + 로그인 셸: ec2-user, ssm-user, 담당자가 만든 계정) → `docker` 그룹. docker 그룹은 사실상 root 권한이지만, 서버 접근 자체가 접근자 SG(관리자·프로젝트 수행원)로 제한됨 |
| 나중에 생기는 계정 | `ssm-user`(Session Manager 첫 접속 때 생성) 등은 타이머 `docker-group-sync.timer`가 5분마다 그룹에 넣음 → **다음 접속부터** 사용 |
| 소켓 | `/run/docker.sock` `root:docker 0660`. 원격 API(TCP 2375/2376)는 열지 않음 (`daemon.json`의 `hosts`는 지움) |
| `daemon.json` (항상) | `no-new-privileges: true`(컨테이너 안 권한 상승 차단), 로그 순환 `json-file` 10MB × 3, `live-restore: true`(데몬 재시작 때 컨테이너 유지), `data-root`(`docker_data_root`를 줄 때) |
| 다시 실행할 때 | docker가 이미 같은 버전이어도 서비스·`daemon.json`·그룹 설정은 매번 코드대로 맞춤. 바뀐 게 있을 때만 재시작 |

- `daemon.json`에 다른 설정을 손으로 넣었다면 유지되고, 위 항목만 코드 값으로 덮어씁니다.
- `no-new-privileges` 때문에 컨테이너 안에서 `sudo`·setuid 프로그램이 동작하지 않습니다 (보안 기본값).

### 바이너리 업로드 (구축 담당자)

사이트는 보통 인터넷이 안 되므로 **담당자가 인터넷 되는 PC에서 받아 고객 반입 절차로 옮긴 뒤** 도구 버킷에 올립니다.

| 도구 | 받는 곳 | 올릴 위치 (`s3://<접두어>-s3-tools-01/…`) |
|---|---|---|
| kubectl | `https://dl.k8s.io/release/v<버전>/bin/linux/amd64/kubectl` (+ `.sha256`) | `kubectl/<버전>/linux-amd64/kubectl` |
| helm | `https://get.helm.sh/helm-v<버전>-linux-amd64.tar.gz` (+ `.sha256sum`) → 압축을 풀어 `linux-amd64/helm` | `helm/<버전>/linux-amd64/helm` |
| k9s | `https://github.com/derailed/k9s/releases` `k9s_Linux_amd64.tar.gz` (+ `checksums.sha256`) → 압축을 풀어 `k9s` | `k9s/<버전>/linux-amd64/k9s` |
| docker | `https://download.docker.com/linux/static/stable/x86_64/docker-<버전>.tgz` | `docker/<버전>/linux-amd64/docker.tgz` (tgz 그대로) |
| awscli | `https://awscli.amazonaws.com/awscli-exe-linux-x86_64-<버전>.zip` (+ `.sig`, AWS 공개키로 서명 확인) | `awscli/<버전>/linux-amd64/awscli.zip` (zip 그대로) |

```bash
# 예) kubectl 1.33.4 (다른 도구도 같은 방식)
curl -LO https://dl.k8s.io/release/v1.33.4/bin/linux/amd64/kubectl
curl -LO https://dl.k8s.io/release/v1.33.4/bin/linux/amd64/kubectl.sha256
echo "$(cat kubectl.sha256)  kubectl" | sha256sum -c -          # 공식 값 확인

# 반입 후 올리기 (AWS CLI 또는 S3 콘솔 > 업로드. 경로는 위 표와 정확히 같게)
aws s3 cp kubectl s3://<접두어>-s3-tools-01/kubectl/1.33.4/linux-amd64/kubectl

# tfvars에 넣을 sha256 = 올린 파일 그대로의 값 (helm·k9s는 압축을 푼 파일, docker·awscli는 tgz·zip 파일)
sha256sum kubectl
```

- Windows PC면 `certutil -hashfile <파일> SHA256` (소문자로 넣음)
- 고객 반입 검사(백신 등)를 거치면서 파일이 바뀌면 sha256이 달라져 설치가 Failed로 남습니다 → 올린 파일 기준 값을 넣습니다.
- 버전 확인: awscli는 zip을 풀어 `aws/dist/aws --version`
- Graviton 서버면 `amd64`/`x86_64` 대신 `arm64`/`aarch64` 파일, 경로는 `linux-arm64`

## EKS와의 연결 (04-eks에서)

**04-eks가 클러스터와 함께 이 서버를 만듭니다** (2026-12-04 03-compute에서 이동: EC2 단계 없이 EKS만 만들 수 있게). 1차 조합은 `ec2-common` 대신 `deployment/eksadm-common` (서브넷: 태그 `Use-eksadm` → `Use-ec2`, routable. 서버 접근 SG: `ec2-common/src/sg_rules.csv`와 같은 규칙). EBS 자동 증설·주말 중지는 02-shared Lambda(`ec2-ops`)를 씀 (기본 꺼짐). 내부망 연결이 주 용도라 routable 서브넷만 씀 (EKS 대역 안 씀).
- EKS API(443): 클러스터 SG에 이 서버 SG를 출발지로 허용
- 클러스터 권한: 이 서버 역할을 access entry로 클러스터 관리자 등록
- kubeconfig: 05-eks-node가 SSM 연결로 만듦
