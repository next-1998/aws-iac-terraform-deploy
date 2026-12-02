# PoC: OpenSearch Serverless 폐쇄망 확인

## 결과 (2026-12-02, 테스트 계정, ap-northeast-2, classic endpoint) — destroy 완료

| # | 확인 | 결과 |
|---|---|---|
| 0 | 인터넷 차단 | ✅ BLOCKED |
| 1 | 컬렉션 주소 → VPC 안 사설 IP | ✅ (classic endpoint가 private hosted zone 생성) |
| 2 | 클라이언트 → Firehose(VPC 설정) → 비공개 컬렉션 | ✅ 한 줄 레코드 3건 모두 인덱스에 들어감 |
| 3 | 여러 줄을 묶은 레코드 | ❌ bulk 요청이 깨짐 (`Malformed action/metadata line`) — **같은 배치의 다른 레코드까지 실패**. OpenSearch 목적지에는 레코드 하나 = 문서 하나로만 보내야 함 → Firehose 5KB 올림 과금을 피할 수 없음 |
| 4 | CloudWatch Logs 구독 → Firehose → OpenSearch (D) | ❌ Firehose 생성 실패: `DecompressionProcessor is currently only supported for destination type S3, Splunk and Snowflake` → Lambda 없이는 불가 |
| 5 | 정책·컬렉션을 AWS API만으로 | ✅ (REST API·Lambda 없음) |
| - | S3 전체 백업 (AllDocuments) | ✅ |
| 6 | nextgen endpoint | 확인 안 함 (classic으로 충분) |

참고: 테스트 스크립트에서 고친 것 — AWS CLI `--record`는 파일(`file://`)로, OpenSearch Serverless 요청에는 `x-amz-content-sha256` 헤더 필요.

03-opensearch 형태를 Serverless로 정하기 전에, **인터넷·NAT가 없는 VPC에서** 아래가 되는지 확인합니다. 버리는 코드입니다 (단계 코드 아님, module repo 미사용). 확인이 끝나면 destroy.

## 확인 항목

| # | 확인 | 결과 위치 (`/var/log/poc-result.log`) |
|---|---|---|
| 0 | VPC에 인터넷이 정말 없는지 | `RESULT internet=BLOCKED` |
| 1 | 컬렉션 주소가 VPC 안에서 사설 IP로 풀리는지 (VPC endpoint DNS) | `== 1` 아래 IP |
| 2 | **비용 옵션 경로**: 클라이언트 → Firehose(VPC 설정) → 비공개 컬렉션 | `RESULT search_poc-direct=3 docs` |
| 3 | 여러 줄을 묶은 레코드가 문서로 나뉘는지 (fluent-bit `simple_aggregation`) | direct 결과에 `direct-agg-1`, `direct-agg-2`가 따로 있으면 나뉨. 3이 아니라 2면 안 나뉨 |
| 4 | **D 방식 경로**: CloudWatch Logs → 구독 필터 → Firehose(압축 풀기 + 메시지 추출, Lambda 없음) → 비공개 컬렉션 | `RESULT search_poc-cwlogs=2 docs` |
| 5 | 보관 기간(lifecycle)·권한(data access)·네트워크 정책이 **AWS API만으로** 만들어지는지 | apply 성공 여부 |
| 6 | endpoint 방식 비교 (classic / nextgen) | `aoss_endpoint_type`을 바꿔 각각 apply |

Dashboards 접속(IAM 콘솔 로그인, SAML)은 사람이 브라우저로 확인해야 하므로 이번 자동 확인에서 뺐습니다. 1차 결과가 좋으면 따로 확인합니다.

## 구성

```text
폐쇄 VPC (10.250.0.0/24, AZ 2개, IGW·NAT 없음)
  ├─ interface endpoint: logs, kinesis-firehose, ssm, ssmmessages, ec2messages
  ├─ OpenSearch Serverless endpoint (classic 또는 nextgen)   ← 확인 대상
  ├─ Firehose ENI (direct, cwlogs 스트림)
  └─ 테스트 EC2 (AL2023, t3.micro): 부팅 때 테스트 실행
OpenSearch Serverless 컬렉션 (time series, 대기 복제본 끔, 공개 차단, SourceVPCEs만)
S3 버킷: Firehose 백업 (direct는 전체, cwlogs는 실패분만)
```

## 실행

테스트 계정, 리전 ap-northeast-2 기준. AWS 자격 증명(관리자급)이 있는 곳에서:

```bash
cd 03-opensearch/poc-closed-network
terraform init
terraform apply                                   # classic endpoint
# 10분쯤 뒤 (컬렉션 생성 + 테스트 4분)
#   콘솔 EC2 → client 인스턴스 → 연결 → Session Manager
#   sudo cat /var/log/poc-result.log
terraform apply -var aoss_endpoint_type=nextgen   # nextgen으로 바꿔 다시 (EC2가 다시 만들어져 테스트 재실행)
terraform destroy
```

- 결과를 콘솔에서 직접 보려면 `-var 'admin_principal_arns=["arn:aws:iam::<계정>:role/<내 역할>"]'`
- 실패하면 S3 버킷의 `direct-errors/`, `cwlogs-errors/`와 Firehose 콘솔의 오류 메시지를 확인

## 비용 (켜 두는 동안, 대략)

- OpenSearch Serverless: 대기 복제본 끔 = 1 OCU (색인 0.5 + 검색 0.5) → us-east-1 기준 시간당 약 $0.24 (서울은 조금 더)
- interface endpoint 6개 x AZ 2개, Firehose VPC 전송 AZ 시간, t3.micro
- **합계 시간당 $0.5 안팎. 확인이 끝나면 바로 destroy**

## 결과에 따른 다음 단계

| 결과 | 다음 |
|---|---|
| 2·4 모두 성공 | Serverless로 03-opensearch 구현 (`cloudwatch` 기본 + `firehose` 비용 옵션) |
| 2만 성공 (4 실패) | D 방식 대신 D'(fluent-bit 2차 출력 → Firehose) |
| 2·4 모두 실패 | 폐쇄망 Serverless 불가 → 일반 도메인 + `04-opensearch-config` |
| 3 실패 (묶은 레코드가 한 문서) | 비용 옵션의 5KB 과금 대책을 다시 검토 |
