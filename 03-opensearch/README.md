# 03-opensearch (설계 초안)

> **상태: 초안.** 코드 없음. 아래 "정할 것"을 확정한 뒤 구현합니다.

로그 검색·분석용 OpenSearch와, 로그를 넣는 Firehose를 만드는 단계입니다 (state 하나). **00-bootstrap, 01-network, 02-shared 값만 읽고** 03-compute·03-database·03-cache와 서로 읽지 않으므로 동시에 배포할 수 있습니다.
04-eks가 이 단계의 결과(Firehose ARN)를 읽어 로그를 보냅니다 → **apply 순서는 03-opensearch → 04-eks**.

OpenSearch는 **추가 조회 수단**입니다. 로그 보관은 지금처럼 CloudWatch(단기)·S3(장기)가 맡고, OpenSearch가 멈춰도 로그는 S3에 남습니다.

## 지킬 원칙 (CLAUDE.md)

- 단계 번호: 같은 번호끼리 읽지 않음. 번호가 밀려도 원칙을 지킴
- 네트워크: routable은 01-network가 서브넷·태그를 만들고, internal은 각 단계가 직접
- **Lambda 사용 지양** (운영 관리 포인트). 로그 경로에도, 설정에도 Lambda를 두지 않음

## 지금의 로그 수집 (참고)

모든 로그는 CloudWatch 또는 S3에 수집되고, 최종적으로 S3에 모입니다 (00-bootstrap `enable_log_subscription = true`일 때 CloudWatch → S3 복사).

| 로그 | 수집 위치 | OpenSearch로 보내는 경로 |
|---|---|---|
| EKS Pod·노드 (fluent-bit) | CloudWatch → S3 | 구독 필터 → Firehose, 또는 **비용 옵션**(아래) |
| EKS 컨트롤 플레인, RDS·Aurora, ElastiCache, EC2 OS·인증, Lambda | CloudWatch → S3 | 구독 필터 → Firehose (AWS가 CloudWatch로 내보내므로 비용 옵션 없음) |
| VPC Flow Logs, CloudTrail | S3만 | 설정을 바꿔 CloudWatch·Firehose로도 보내야 가능 → **이번 범위 밖** |
| ALB·NLB 접근 로그, S3 서버 접근 로그 | S3만 (AWS가 S3 출력만 지원) | OpenSearch Ingestion(관리형, 상시 비용)만 가능 → **이번 범위 밖** |

1차 범위는 **EKS 로그**입니다. 다른 CloudWatch 로그는 같은 방식(구독 필터)으로 나중에 추가할 수 있게 둡니다.

## EKS 로그 수집 방식 (04-eks `eks_pod_log_destination`)

| 값 | 경로 | CloudWatch | S3 장기 보관 | 용도 |
|---|---|---|---|---|
| `cloudwatch` (**기본**) | fluent-bit → CloudWatch ─(구독 필터)→ Firehose → OpenSearch | ✅ | ✅ 00-bootstrap 계정 구독 (지금 그대로) | 기본. CloudWatch Logs Insights로도 조회 |
| `firehose` (**비용 옵션**) | fluent-bit → Firehose → OpenSearch + S3 | ❌ | ✅ **Firehose가 전체 로그를 S3에도 저장** (AllDocuments) | 로그량이 많아 CloudWatch 수집 비용이 문제일 때 |

- 두 방식 모두 Lambda 없음. 대상은 **Pod·노드 로그만** (fluent-bit가 보내는 로그). 컨트롤 플레인은 항상 CloudWatch
- 비용 옵션에서는 Pod 로그를 CloudWatch에서 볼 수 없음 (OpenSearch에서만 조회). S3 경로는 기존 규칙과 같게 `<VPC>/eks/<클러스터>/pod/…`
- OpenSearch를 쓰지 않는 사이트는 `cloudwatch`로 두고 03-opensearch를 배포하지 않음 (지금과 같음)
- homenic 방식(fluent-bit → OpenSearch 직접)은 쓰지 않음: S3 보관 경로가 끊기고, OpenSearch 장애 시 fluent-bit 버퍼가 차면 유실

### 비용 비교 (Pod 로그 월 1TB, us-east-1 단가, OpenSearch 비용 제외)

| | `cloudwatch` | `firehose` |
|---|---|---|
| CloudWatch 수집 ($0.50/GB) | 약 $500 | 0 |
| S3 보관용 Firehose (00-bootstrap, 동적 파티셔닝 포함) | 약 $50 | 0 |
| OpenSearch용 Firehose (수집 $0.029/GB, 압축 풀기 $0.00325/GB, VPC 전송 $0.01/GB) | 약 $45 | 약 $40 |
| VPC 전송 AZ 시간 ($0.01/AZ·시간, 2 AZ) | 약 $15 | 약 $15 |
| **합계** | **약 $610** | **약 $55** |

- 서울 리전 단가는 구현 전에 Pricing Calculator로 다시 확인
- **5KB 올림 주의**: Firehose는 레코드 하나를 최소 5KB로 과금. 로그 한 줄(수백 바이트)씩 보내면 실제 양의 10~20배로 과금되어 CloudWatch와 비슷해짐 → 비용 옵션에서는 fluent-bit Firehose 출력의 **`simple_aggregation`을 코드에서 항상 켬**

## OpenSearch 형태 (결정 필요)

일반 도메인은 권한 매핑·보관 정책을 **OpenSearch REST API로만** 설정할 수 있고, 도메인이 VPC 안이라 VPC 안의 무언가가 대신 호출해야 합니다. Lambda를 쓰지 않으면서 번호 원칙을 지키는 방법:

| 방법 | 번호 | 장점 | 단점 |
|---|---|---|---|
| **① OpenSearch Serverless (제안)** | 03 유지 | 권한(data access policy), 보관 기간(lifecycle policy), VPC 접근(VPC endpoint)이 **모두 AWS API** → Terraform이 전부 관리, drift 감지. REST API 호출이 필요 없음. 로그용 time-series 유형 | OCU 단위 최소 비용(작은 개발 환경에선 일반 도메인보다 비쌀 수 있음). 일반 도메인과 기능 차이 |
| ② 번호 밀기 (04-opensearch, 05-eks, 06-pod) + eksadm SSM 문서 | 04 | 일반 도메인 | 검증 끝난 04-eks·05-pod의 폴더·state·Parameter Store 경로 변경. EKS 없는 사이트도 eksadm 필요 |
| ③ 04-eks에서 eksadm SSM 문서로 설정 | 03 유지 | 일반 도메인, 변경 적음 | OpenSearch 설정이 EKS 단계에 섞임. EKS 없이 OpenSearch만 쓰는 사이트는 설정할 곳 없음 |

②·③은 SSM 문서가 설정이 바뀔 때만 실행되므로, Dashboards에서 손으로 바꾼 설정은 plan에 나타나지 않습니다.

## 설계 (형태와 무관한 공통)

| 항목 | 내용 |
|---|---|
| 이름 | OpenSearch `<접두어>-os-<키>-01` (도메인 28자·컬렉션 32자 한도 → 키 짧게), SG `<접두어>-sg-os<키>-01`, 접근자 SG `<접두어>-sg-os<키>acc-01`, 키 `<접두어>-kms-opensearch-01`, Firehose `<접두어>-fh-os<경로>-01`, 역할 `<접두어>-role-fhos<경로>-01`. **NAMING.md에 유형 코드 `os` 추가** |
| 배치 | VPC 안에서만 접근 (public 접근 없음) |
| 서브넷 | routable: 01-network `purpose_subnets`의 `use`에 `opensearch` → 태그 `Use-opensearch` + `Tier = private` 서브넷이 AZ마다 하나씩 있으면 그것 (일부 AZ만이면 plan에서 막음). internal: 없으면 이 단계가 내부 대역 data 칸 **예비 /26 (3번 칸)**에 자기 서브넷 `<접두어>-sbn-os-01-<AZ>`·라우트 테이블을 만듦. 내부 대역도 없으면 plan에서 막음 |
| 접근 | 443 ← 태그 `Access-opensearch` 서브넷 대역 (routable은 01-network, internal EC2 자기 서브넷은 03-compute가 붙임) + Firehose SG + `allowed_cidrs`. 그 밖은 SG 규칙 CSV. 접근자 목록은 접근자 SG로 (운영 모드면 project_* 제외) |
| 권한 | 사람 관리자 `admin_role_arns`, Firehose 역할은 로그 인덱스 쓰기만. 비밀번호 없음 (IAM) |
| 암호화 | 저장 KMS(`opensearch` 키, 중앙 키 지정 가능), 전송 TLS 1.2 이상 |
| 인덱스 | 클러스터당 하나 `eks-<클러스터>-YYYY-MM-DD` (매일 회전). namespace·pod·container는 fluent-bit `kubernetes` 필터가 넣은 필드로 검색 |
| 보관 | `opensearch_retention_days` (기본 14일 = CloudWatch와 같게). 오래된 로그는 S3 |
| 경보 | 상태 이상, 쓰기 차단, 여유 공간, CPU·메모리 (형태에 따라 지표가 다름). 알림은 02-shared 알림 토픽 |
| 결과 | Parameter Store `/iac/<site>/03-opensearch/opensearch`: 키 → `{ arn, endpoint, dashboards_url, sg_id }`, `ingest`: 경로 → `{ firehose_arn, subscription_role_arn, index }` |

## 수집 경로 (Firehose, 이 단계가 만듦)

| 항목 | 내용 |
|---|---|
| 정하는 곳 | tfvars `opensearch_ingest` = 경로 키 → `{ opensearch, index, source }`. `source`는 `cloudwatch`(구독 필터용) 또는 `direct`(fluent-bit 직접, 비용 옵션) |
| 처리 | `cloudwatch`: `Decompression`(GZIP) → `CloudWatchLogProcessing`(메시지 추출). `direct`: 처리 없음 |
| S3 저장 | `cloudwatch`: 실패 문서만 (원본은 이미 계정 구독으로 S3에 있음). `direct`: **전체 문서** (`<VPC>/eks/<클러스터>/pod/…/YYYY/MM/DD/`) |
| VPC | Firehose ENI를 OpenSearch와 같은 서브넷에, Firehose SG → OpenSearch SG 443 |
| 버퍼 | 5MB 또는 60초 (검색 지연을 짧게) |
| 구독용 역할 | `cloudwatch`일 때만: CloudWatch Logs → 이 Firehose PutRecord. 04-eks가 구독 필터에 씀 |

## module repo에 추가할 것

| 모듈 | 리소스 타입 | 비고 |
|---|---|---|
| (형태 결정 후) OpenSearch 도메인 또는 Serverless 컬렉션·정책 | aws_opensearch_domain / aws_opensearchserverless_* | 새 분류 `analytics` |
| `module/monitor_log/aws-cloudwatch-workload/subscription-filter` | aws_cloudwatch_log_subscription_filter | 04-eks `cloudwatch` 방식 |
| `module/monitor_log/aws-cloudwatch-workload/log-resource-policy` | aws_cloudwatch_log_resource_policy | 일반 도메인 로그 쓰기 (도메인일 때만) |
| `module/monitor_log/aws-firehose-workload/delivery-stream` | (기존) | **OpenSearch(또는 Serverless) 목적지, VPC 설정, S3 전체 저장 모드 추가** (지금은 S3 전용). 같은 리소스 타입이라 기존 모듈 확장 |

## 다른 단계 변경

| 단계 | 변경 |
|---|---|
| 01-network | routable: `purpose_subnets`의 `use`·`access`에 `opensearch` 허용. internal: data 칸 예비 /26을 `opensearch`로 지정 (`internal_data_types`에 `opensearch = 3`) |
| 03-compute | internal EC2 자기 서브넷용: `ec2_subnet_access`에 `opensearch` 허용 |
| 04-eks | `eks_pod_log_destination` (`cloudwatch` 기본 / `firehose`), `eks_logs_to_opensearch` (`cloudwatch`일 때 구독 필터). 03-opensearch `ingest.eks`를 읽음, 없으면 plan 에러. `firehose`면 Pod·노드 로그 그룹을 만들지 않고 fluent-bit 출력을 Firehose로 (`simple_aggregation` 켬), fluentbit Pod Identity 역할에 Firehose PutRecordBatch 권한 |
| NAMING.md | `os` 유형 코드, S3 경로에 비용 옵션 Pod 로그 추가 |

## 정할 것 (확정 필요)

| # | 항목 | 제안 | 대안 |
|---|---|---|---|
| 1 | OpenSearch 형태 | **① Serverless** | ② 번호 밀기 + 일반 도메인, ③ 04-eks에서 설정 + 일반 도메인 |
| 2 | Firehose를 어디서 만드나 | **03-opensearch** (04-eks는 구독 필터나 fluent-bit 출력만) | 04-eks에서 |
| 3 | 1차 범위 | **EKS 로그** (다른 CloudWatch 로그는 나중에 같은 방식) | CloudWatch 로그 전체 |
| 4 | Dashboards 접속 | `Access-opensearch` 서브넷 서버(eksadm 등)를 거친 SSM 포트 포워딩 | 내부 ALB + SAML |
| 5 | 서브넷 (internal) | data 칸 예비 /26 | 새 칸 할당 |
| 6 | OpenSearch 보관 기간 | 14일 | 더 길게 |

## 구현 전 실계정 확인

1. Firehose → OpenSearch(형태별)에서 `Decompression` + `CloudWatchLogProcessing`이 Lambda 없이 동작하고 한 레코드의 여러 로그가 문서로 나뉘는지 → 안 되면 `cloudwatch` 방식도 fluent-bit 2차 출력(D')으로
2. `simple_aggregation`으로 묶은 레코드가 OpenSearch에서 한 줄씩 문서로 나뉘는지
3. 로그 그룹에 계정 구독 정책(00-bootstrap)과 로그 그룹 구독 필터가 함께 걸리는지 (로그 그룹당 2개 한도)
4. ① Serverless일 때: Firehose → 컬렉션을 VPC(폐쇄망 포함)로 보낼 수 있는지, 최소 OCU 비용
5. 서울 리전 단가 (CloudWatch 수집, Firehose, OpenSearch). CloudWatch Logs Infrequent Access 등급이 구독 필터를 지원하는지 (지원하면 `cloudwatch` 방식 비용도 줄어듦)

## 배포 순서

1. 01-network (routable이면 `purpose_subnets`의 `use`·`access`에 `opensearch`)
2. 02-shared (알림 토픽)
3. **03-opensearch** (03-compute·03-database·03-cache와 병렬)
4. (internal EC2 자기 서브넷에서 접근할 때만) 03-compute `ec2_subnet_access`에 `opensearch` → 03-opensearch 다시 apply
5. 04-eks (`eks_pod_log_destination`, `eks_logs_to_opensearch`)
