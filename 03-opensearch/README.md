# 03-opensearch

> **상태**: 구현 완료, **실계정 검증 완료 (2026-12-02, 테스트 계정)**. 결과는 10장.
> **형태**: OpenSearch **Serverless** · **전송**: fluent-bit → OpenSearch 직접 · **사용 여부**: 선택 (기본 끔)

## 1. 한눈에 보기

- EKS **Pod 로그를 검색·분석**하기 위한 OpenSearch입니다.
- **선택 기능**입니다. 쓰지 않는 사이트는 이 단계를 배포하지 않으면 되고, 다른 단계는 지금과 같습니다.
- 로그 **보관은 지금처럼 CloudWatch(단기)·S3(장기)** 가 맡습니다. OpenSearch는 조회 수단을 하나 더하는 것입니다.
- Lambda·Firehose를 쓰지 않습니다.

## 2. 로그 흐름

```text
                       ┌─ CloudWatch ──(계정 구독)──→ S3        ← 지금 그대로 (보관)
fluent-bit (Pod 로그) ──┤
                       └─ OpenSearch Serverless                 ← 추가 (조회, 켰을 때만)
```

- 두 출력은 **서로 독립**입니다. OpenSearch가 멈춰도 CloudWatch·S3 보관은 계속됩니다.
- 노드 로그, 컨트롤 플레인 로그는 OpenSearch로 보내지 않습니다 (CloudWatch·S3만).

## 3. 사용 방법

| 하고 싶은 것 | 설정 |
|---|---|
| OpenSearch를 쓰지 않음 (기본) | `opensearch = null` (또는 배포 안 함), 04-eks `eks_logs_to_opensearch = false` |
| OpenSearch 사용 | 03-opensearch `opensearch = { ... }` 배포 → 04-eks `eks_logs_to_opensearch = true` |
| 일부 namespace만 보냄 | 04-eks `eks_opensearch_namespaces = ["app1", "app2"]` (비우면 모든 Pod 로그) |

## 4. 이 단계가 만드는 것

| 리소스 | 내용 |
|---|---|
| 컬렉션 | `<접두어>-os-<키>-01`, 로그용 time series 유형 |
| 암호화 | KMS 키 `<접두어>-kms-opensearch-01` (생성 후 키 변경 불가) |
| VPC endpoint | `<접두어>-vpce-aoss-01`. **01-network의 VPC endpoint 서브넷·공용 SG(VPC 대역 → 443)에 둠** (다른 interface endpoint와 같은 방식). 새 서브넷·SG 없음 |
| 네트워크 정책 | 공개 차단, 이 VPC endpoint만 (컬렉션 + Dashboards). 폐쇄망에서 동작 확인함 (PoC) |
| 보관 기간 | 기본 14일 후 인덱스 삭제 (`opensearch.retention_days`) |
| 관리자 권한 | Terraform 실행 역할 + `opensearch.admin_role_arns` → 조회·관리, Dashboards |
| 결과 | Parameter Store `/iac/<site>/03-opensearch/opensearch` (name, arn, endpoint, host, dashboards_url, vpce_id 등) → 04-eks가 읽음 |

- 읽는 값은 01-network뿐입니다. 03-compute·03-database·03-cache와 병렬로 배포할 수 있습니다.
- 접근 제어는 네트워크(VPC 안)가 아니라 **IAM + data access 정책**이 맡습니다. 공용 SG가 VPC 대역 전체에 443을 열어 두므로 별도 `Access-*` 태그가 필요 없습니다.
- plan에서 막는 경우: 이름이 32자를 넘을 때(`opensearch.key`를 줄임), 01-network에 VPC endpoint 서브넷·공용 SG가 없을 때(interface endpoint가 하나도 없음)

## 5. 04-eks에서 바뀌는 것 (켰을 때만)

- fluent-bit에 **OpenSearch 출력을 하나 추가**합니다 (설정은 6장).
- fluent-bit 역할에 OpenSearch 쓰기 권한을 줍니다.
  - IAM: `aoss:APIAccessAll`
  - OpenSearch data access 정책: `eks-<클러스터>-*` 인덱스 생성·쓰기. **04-eks가 직접 만듭니다** (03은 04의 역할을 읽을 수 없으므로).
- 추가 VPC endpoint는 필요 없습니다.

## 6. fluent-bit OpenSearch 출력 설정

요구사항이 아직 적어 **homenic**(`aws-for-fluent-bit` 모듈)의 기본값을 출발점으로 씁니다.

| 설정 | homenic | 적용 | 바꾼 이유 |
|---|---|---|---|
| Port / TLS | 443 / On | 그대로 | |
| AWS_Auth | On | 그대로 | |
| AWS_Service_Name | (비움) | `aoss` | Serverless |
| AWS_Region | us-east-1 | 현재 리전 | |
| Buffer_Size | 5m | 그대로 | |
| Time_Key | `@timestamp` | 그대로 | |
| Generate_ID | Off | 그대로 | time series는 문서 ID 지정 불가 |
| Write_Operation | create | 그대로 | |
| Suppress_Type_Name | On | 그대로 | |
| Logstash_Format | Off | **On** | 날짜별 인덱스 → 보관 기간 정책 적용 |
| 인덱스 | `aws-fluent-bit` | **`eks-<클러스터>-YYYY-MM-DD`** | 클러스터 구분 |
| Match | 모든 로그 | **Pod 로그만** | 노드 로그 제외 |
| HTTP_User / Passwd | 옵션 | **사용 안 함** | 비밀값 없이 IAM만 |

homenic에서 가져오지 않는 것:

- **일반 도메인 모듈**: 권한·보관 설정에 OpenSearch REST API가 필요해 원칙과 충돌합니다.
- **Serverless IAM 권한 방식**: homenic은 `aoss:CreateIndex` 등을 IAM에 넣는데, 이는 data access 정책 권한입니다. IAM에는 `aoss:APIAccessAll`이 필요합니다 (그대로 쓰면 403).

## 7. 기본값 (사이트별로 변경 가능)

| 항목 | 기본값 |
|---|---|
| 사용 여부 | 끔 |
| 수집 범위 | 모든 Pod 로그 |
| 보관 기간 | 14일 |
| 대기 복제본 | 운영 모드에서만 켬 (그 밖에는 비용 절감) |
| Dashboards 접속 | eksadm 서버를 거친 SSM 포트 포워딩 + IAM 로그인 |

## 8. 배포 순서

1. 01-network (interface endpoint가 하나 이상 있어야 함. 변경 없음)
2. **03-opensearch** (03-compute·03-database·03-cache와 병렬)
3. 04-eks (`eks_logs_to_opensearch = true`)

## 9. 구현 전 확인할 것

| # | 확인 | 방법 |
|---|---|---|
| 1 | EKS fluent-bit 애드온의 OpenSearch 출력이 Serverless(`aoss`)에 적재되는지 | 테스트 클러스터 |
| 2 | OpenSearch 출력이 막혀도 CloudWatch 출력이 계속 되는지 | 테스트 클러스터 |
| 3 | 폐쇄망에서 Dashboards 로그인 | 테스트 클러스터 |

## 10. 실계정 검증 결과 (2026-12-02)

테스트 계정, 폐쇄망 VPC(`enable_public = false`), 00-bootstrap → 01-network → 02-shared → 03-compute → **03-opensearch** → **04-eks(`eks_logs_to_opensearch = true`)** 배포 후 확인, 전체 destroy까지 완료.

| 확인 | 결과 |
|---|---|
| 03-opensearch apply | ✅ 컬렉션·VPC endpoint·정책 4개·KMS 키 (단, 아래 ⚠️ vpce 서브넷 IP 부족을 테스트 환경에서 해결한 뒤) |
| 컬렉션 주소 → VPC 안 사설 IP | ✅ |
| fluent-bit(EKS community 애드온) → Serverless(`aoss`) 적재 | ✅ 15분 동안 문서 약 5,800건, 인덱스 `<클러스터>-YYYY-MM-DD`, Kubernetes 정보·JSON 로그 필드 포함 |
| 출력 독립성 | ✅ OpenSearch 쓰기를 막아도(data access 정책 삭제) fluent-bit는 403을 기록하며 재시도하고, CloudWatch 수집은 계속됨 |
| drift 감지·복구 | ✅ 손으로 지운 data access 정책을 다음 apply가 다시 만듦 → 적재 재개 |
| destroy | ✅ 04 → 00 역순, 잔여 리소스 0 |

발견한 것:

- ⚠️ **vpce 서브넷 IP 부족**: OpenSearch endpoint ENI도 01-network VPC endpoint 서브넷의 IP를 AZ마다 1개 씀. 테스트 환경은 vpce `/28`(11개)에 interface endpoint 11개라 남은 IP가 0 → `ConflictException ... Insufficient free addresses`. 01-network의 용량 검사(`interface_endpoints ≤ vpce 용량`)는 OpenSearch endpoint를 세지 않아 plan을 통과함 → **보완함**:
  - 01-network `vpce_reserved_ips`(03-opensearch를 쓰면 1)를 용량 검사에 더한다 (`interface_endpoints + vpce_reserved_ips ≤ vpce 용량`).
  - 03-opensearch도 01-network 계약 `endpoints.vpce_capacity`로 남은 자리를 확인해, 없으면 plan에서 막는다.
- 문서 거부 20건 (AOSS 지표 `IngestionDocumentErrors`): fluent-bit 오류 로그에는 없음. 재시작 때 재전송한 중복으로 추정, 미확정. 앱 로그가 많아지면 JSON 필드 형식 충돌이 생길 수 있음 → `Merge_Log_Key`로 하위 필드에 넣는 방안 검토
- EKS 관리 서버(eksadm) 도구(kubectl 등)는 00-bootstrap tools 버킷에 미리 올려 둬야 설치됨 (새 계정은 비어 있음)

### Dashboards 접속 방법 (미확인, 사용자가 브라우저로 확인할 것)

컬렉션이 VPC 안 전용이라 eksadm을 거친 포트 포워딩이 필요합니다.

1. PC에 AWS CLI, Session Manager plugin, 관리자 역할(`opensearch.admin_role_arns`) 자격 증명
2. `aws ssm start-session --target <eksadm 인스턴스 ID> --document-name AWS-StartPortForwardingSessionToRemoteHost --parameters host=<컬렉션 호스트>,portNumber=443,localPortNumber=443`
3. hosts 파일에 `<컬렉션 호스트>`를 `127.0.0.1`로 (인증서 이름 일치)
4. AWS 콘솔 → OpenSearch Serverless → 컬렉션 → Dashboards URL (IAM 로그인)
5. Discover에서 인덱스 패턴 `<클러스터 이름>-*`

---

## 부록 A. 왜 이렇게 정했나

| 결정 | 이유 |
|---|---|
| Serverless (일반 도메인 아님) | 보관·권한·네트워크 설정이 모두 AWS API → Terraform으로 전부 관리. 일반 도메인은 REST API가 필요해 Lambda나 서버(eksadm) 의존이 생김 |
| 폐쇄망 가능 | PoC로 확인 (`poc-closed-network/README.md`) |
| CloudWatch → OpenSearch 연결 안 씀 | Firehose가 OpenSearch로 보낼 때 압축 해제를 지원하지 않아 Lambda가 필요 |
| Firehose 안 씀 | 로그 한 줄마다 최소 5KB로 과금 → 로그가 많으면 비쌈 (월 1TB에 약 $485 예상) |
| fluent-bit → OpenSearch 직접 | 추가 비용 없음. 보관 출력을 함께 두어 유실 걱정 없음 |

## 부록 B. 나중에 추가할 수 있는 것: 비용 모드

Pod 로그를 CloudWatch 대신 **S3에 바로 저장**해 CloudWatch 수집 비용(월 1TB에 약 $500)을 없애는 옵션입니다. 대신 CloudWatch에서 Pod 로그를 볼 수 없고 OpenSearch로 조회합니다. fluent-bit 출력 하나만 바꾸면 되므로 필요할 때 추가합니다 (`eks_pod_log_destination = "s3"`).

## 부록 C. 구현 목록

| 위치 | 작업 |
|---|---|
| module repo | `module/analytics/aws-opensearchserverless-workload/` 아래 collection, security-policy, access-policy, lifecycle-policy, vpc-endpoint |
| 03-opensearch | 이 단계 (`deployment/opensearch-core`) |
| 04-eks | 변수 2개(`eks_logs_to_opensearch`, `eks_opensearch_namespaces`), fluent-bit 출력, fluentbit 역할 IAM 권한, data access 정책 (`opensearch.tf`) |
| 모든 단계 `common_variables.tf` | `central_kms_key_arns`에 `opensearch` 용도 추가 |
| NAMING.md, README.md | 유형 코드 `os`, 단계 표 |

처음 설계와 달라진 점: OpenSearch용 서브넷·SG를 따로 만들지 않고 01-network VPC endpoint 서브넷·공용 SG를 씀 → 01-network·03-compute 변경, `Use/Access-opensearch` 태그, 내부 대역 칸이 모두 필요 없어짐.
