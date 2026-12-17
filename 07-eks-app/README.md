# 07-eks-app — 서비스용 Pod 보조 배포

> **상태**: **구현 (2026-12-11, mock 테스트 14개 통과, 실계정 검증 전)**, **실계정 검증 2026-12-14 → 5장 끝** (runAsNonRoot 수정 → 실계정 재확인 통과), 06 Istio 연동 (2026-12-13, 16개 통과). 관리용 Pod는 [06-eks-pod](../06-eks-pod/README.md)에서 다룹니다.
>
> EKS 접속·실행 위치는 06-eks-pod와 같은 코드입니다 → [06-eks-pod README 0장](../06-eks-pod/README.md#0-eks-접속-0607-공용-코드-있음). 이 단계 스위치는 `eks_app_enabled`, 서비스용 배치 값은 `placement.svc`.

## 1. 한눈에 보기

**앱 배포의 기본은 CI/CD입니다.** 이 단계는 **이미 만들어진 이미지를 바로 올리는 보조 배포**입니다 (사용자 결정, 2026-12-04·12-11).

- 소스에서 이미지를 만들어 배포하는 앱, 기능이 많이 필요한 앱(HPA, 볼륨, AWS 권한, Secret 등)은 **CI/CD 파이프라인**이 배포합니다.
- **한 앱은 07 또는 CI/CD 한쪽만** 관리합니다. 같은 앱을 둘이 관리하면 서로 덮어씁니다.
- 선택 단계입니다. 앱을 넣지 않으면(`apps = {}`) 아무것도 만들지 않습니다.
- 06-eks-pod가 깔아 둔 기반(IngressClass, Pod Security 수준, 레지스트리)을 씁니다 → 06-eks-pod 다음 번호
- 관리용 변경(06-eks-pod)이 서비스 배포에 영향을 주지 않도록 state를 분리합니다.

## 2. 노드 배치 (06-eks-pod와 같은 원칙)

| 클러스터 구성 | 서비스용 Pod |
|---|---|
| 관리 노드(mgmt 칸) + 서비스 노드(svc 칸) | svc 노드에만 (`nodeSelector: iac/role = svc`) |
| mgmt 칸 노드그룹만 | 같은 노드 공유 (배치 지정 없음) |

판단은 05-eks-node 계약 값(`placement.separated`)으로 코드가 자동으로 합니다.

## 3. 앱 입력 (`terraform.tfvars` `apps`)

| 항목 | 규칙·기본값 |
|---|---|
| 이름 (키) | Deployment·Service·Ingress 이름. 소문자로 시작, 소문자·숫자·-, 40자 이하 |
| `namespace` | 이 단계가 만듦. 시스템 namespace(default, kube-system 등) 안 됨. 다른 곳에서 이미 만든 namespace면 apply 실패 |
| `image` | 레지스트리 아래 `app/<서비스>/<이름>:<태그>`. **태그 필수, `latest` 안 됨** |
| `replicas` | 기본 2. 2 이상이면 PDB(한 번에 하나씩만 중단)도 만듦 |
| `cpu`, `memory` | requests (필수, 예: `250m`, `512Mi`) |
| `cpu_limit`, `memory_limit` | cpu limit은 넣을 때만 (기본 없음), memory limit 기본 = memory |
| `port` | 넣으면 Service(ClusterIP) 만듦 |
| `ingress` | `{ host (선택), path (기본 "/"), scheme (기본 internal) }`. port 필요. 06 LB Controller의 IngressClass(ALB, 대상 = Pod IP), HTTP(80)만. 폐쇄망 사이트는 internet-facing 안 됨 | 06에서 **Istio**를 골랐으면 IngressClass `istio`로 gateway(앞단 NLB)를 지나고 ALB 주석을 붙이지 않음, scheme은 06 gateway와 같아야 함
| `env` | 환경 변수 (비밀값은 넣지 않음) |
| `run_as_root` | 기본 false. 아래 컨테이너 보안 기본값 중 runAsNonRoot만 풂. 06 Pod Security가 restricted면 안 됨 |

예시는 [terraform.tfvars](terraform.tfvars).

**만드는 것**: namespace, Deployment, Service(포트가 있을 때), Ingress(`ingress`가 있을 때), PDB(replicas 2 이상). 06에서 Istio를 켰으면 namespace에 sidecar 주입 라벨 `istio-injection=enabled`도 (06 `istio.inject_app_namespaces`)

**자동으로 정하는 것**
- 레지스트리: `image_registry`, null이면 **이 계정 ECR `svc`** (`<계정>.dkr.ecr.<리전>.amazonaws.com/svc`, 접두어 `app_repository_prefix`). 앱 이미지는 각 계정에 둠: CI/CD 구성이라 06 관리용 이미지가 DevOps 중앙 ECR(`mgmt/`)이어도 07은 따라가지 않음 (사용자 결정 2026-12-17). 06 Kyverno `restrict-registries`도 이 계정 `svc`를 자동 허용
- 이미지 확인: 같은 리전 ECR(같은 계정 또는 다른 계정)이면 이미지 태그가 있는지 plan 때 확인하고, 없으면 막음 (`deployment/ecr-image-check`, 06과 같은 코드). 다른 레지스트리면 경고만
- namespace 라벨: 06 Pod Security 수준(enforce·warn·audit)을 07이 만드는 namespace에도 붙임
- 컨테이너 보안 기본값: runAsNonRoot, seccomp RuntimeDefault, 권한 상승 금지, capabilities 모두 제거 (restricted 수준)

**plan을 막는 경우**: 레지스트리 없음, 이미지 없음(같은 계정 ECR), ingress를 쓰는데 06 IngressClass 없음, 폐쇄망에서 internet-facing, restricted인데 root 실행, Istio gateway와 scheme이 다른 Ingress

**넣지 않은 것** (보조 배포라 제외, 필요하면 CI/CD에서): CSV 입력, HPA, PVC, Pod Identity(AWS 권한), Secret 참조, namespace 한도, HTTPS 인증서

## 4. 정할 것

| # | 항목 | 상태 |
|---|---|---|
| 1 | 워크로드 배포 방식 | 정함: 기본은 CI/CD, 07은 이미 만들어진 이미지 보조 배포. 한 앱은 한쪽만 |
| 2 | 앱 입력 형식 | 정함 (3장, 2026-12-11) |
| 3 | OpenSearch 로그 | 서비스 namespace를 05-eks-node `eks_log_namespaces`에 넣으면 namespace별 로그 그룹·인덱스 |
| 4 | 이미지 저장소 | 정함 (2026-12-17): 각 계정 ECR `svc/app/<서비스>/…` (관리용은 `mgmt/`) |
| 5 | 이미지 반입 | 이미 있는 이미지를 반입 (06-eks-pod 4장과 같은 방법) |

- 읽는 값: `/iac/<site>/04-eks/cluster`, `/iac/<site>/05-eks-node/nodes`, `/iac/<site>/06-eks-pod/platform`(있으면), `/iac/<site>/01-network/base`(Ingress를 쓸 때)

## 5. 실계정에서 확인할 것

- 앱 하나(포트·Ingress 포함) 배포 → Pod가 svc 노드에 뜨는지, ALB(internal)가 만들어지고 Pod IP로 연결되는지
- 이미지가 없는 태그 → plan에서 막히는지
- restricted namespace에서 기본 보안값으로 Pod가 뜨는지 (이미지가 root 사용자로 만들어졌으면 runAsNonRoot 때문에 실패 → `run_as_root` 또는 이미지 수정)
- destroy 때 Ingress(ALB)가 지워진 뒤 namespace가 지워지는지
- 06 Istio를 켠 사이트: 앱 Pod에 sidecar가 들어가는지, Ingress(`istio`)로 gateway NLB를 거쳐 응답이 오는지 (06 README 9장)

### 실계정 검증 결과 (2026-12-14, 06 Istio·Kyverno·Karpenter 켠 상태)

- 통과: 앱 `web`(nginx-unprivileged, `app/demo/web:1.29`, port 8080, ingress) → namespace 라벨(`istio-injection=enabled`, Pod Security enforce baseline·warn restricted), sidecar 2/2, svc 노드 배치, PDB, Ingress `istio` → gateway NLB → 200. Kyverno 정책 3개 pass
- **문제 (2026-12-14 수정함 → 같은 날 실계정 재확인 통과: root 이미지 `nginx:1.29-alpine`이 "container has runAsNonRoot and image will run as root"로 거부, 정상 앱 200)**: 컨테이너 `securityContext.runAsNonRoot`가 **false**로 들어감. Pod 수준은 true인데 kubernetes provider가 컨테이너 `security_context` 블록의 빠진 값을 false로 채우고, 컨테이너 값이 Pod 값을 덮어씀 → root 이미지도 실행됨. 수정: `deployment/eks-app/main.tf` 컨테이너 `security_context`에도 `run_as_non_root` 지정, 테스트는 실제 Deployment의 Pod·컨테이너 값 확인 (eks-app 출력 `settings.run_as_non_root`)
- 06 계약 `placement.svc.tolerations`에 사이트 taint가 없어 svc 노드그룹에 사이트 taint가 있으면 앱이 그 노드에 못 올라감 (06 README 12장 문제 5)
