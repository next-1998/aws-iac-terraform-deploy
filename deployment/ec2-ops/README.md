# ec2-ops

`02-shared` 단계에서 **EC2 운영 Lambda**(EBS 자동 증설, 주말 중지)를 사이트에 하나씩 만듭니다. 2026-12-04 `ec2-common`(03-compute)에서 옮김 (사용자 결정): 서비스용 EC2(03-compute)와 EKS 관리 서버 eksadm(04-eks)이 같이 쓰고, 03-compute 없이 EKS만 만드는 사이트에서도 eksadm에 쓸 수 있게.

```text
02-shared ── ec2-ops (Lambda 2개, 공용 SG) ──계약 shared.ebs_grow·weekend_stop──▶ 03-compute ec2-common → ec2-was, ec2-webide
                                                                              └──▶ 04-eks eksadm-common → ec2-eksadm
```

| 항목 | 내용 |
|---|---|
| 켜기 | 02-shared `ebs_auto_grow.enabled`, `ec2_weekend_stop.enabled` (기본 꺼짐). 대상은 서버마다 (`auto_grow`, `weekend_stop_enable`) |
| 실행 위치 | 01-network **VPC endpoint 서브넷** (02 단계에는 EC2 서브넷이 없음). Lambda는 VPC endpoint로만 AWS API 호출 |
| SG | 두 Lambda 공용 `<np>-sg-ec2ops-01` (아웃바운드 VPC 대역 443만) → VPC endpoint 서브넷 IP를 AZ마다 1개 씀. 01-network `vpce_reserved_ips`에 1을 더함 (OpenSearch도 쓰면 2). 자리가 없으면 02-shared plan에서 막음 |
| 대상 찾기 | 이름·태그로 찾으므로 서버가 어느 단계에 있든 동작: 알람 `<np>-alm-*-ebsgrow-*`, 태그 `EBS_AUTO_GROW`·`WEEKEND_STOP_ENABLE` |
| 서버 단계 검사 | auto_grow 볼륨이 있는데 증설 Lambda가 꺼져 있으면 03-compute(`ebs_grow_check`)·04-eks(`eksadm`)가 plan에서 막음. 주말 중지는 경고만 |

## 주말 중지 (선택, 협의 후 적용)

| 입력 | 기본값 | 설명 |
|---|---|---|
| `ec2_weekend_stop.enabled` (02-shared) | `false` | `true`면 Lambda(VPC 안, VPC endpoint 서브넷)와 스케줄 2개(중지·시작) 생성 |
| `ec2_weekend_stop.schedule_enabled` | `false` | **협의 전에는 꺼 둠.** 스케줄이 만들어져도 실행되지 않음 |
| `ec2_weekend_stop.stop_schedule` / `start_schedule` | 금 21:00 / 월 07:00 | **임시 값** (EventBridge Scheduler cron, `Asia/Seoul`) |
| `ec2_weekend_stop.dry_run` | `false` | `true`면 중지하지 않고 대상만 로그로 확인 |

- **대상은 태그로 켜고 끕니다.** 서버마다 자기 태그 `WEEKEND_STOP_ENABLE = "true"`일 때만 대상입니다(`ec2-<용도>`의 `weekend_stop_enable`). 태그 하나 때문에 다른 서버까지 중지되던 기존 버그는 고쳤습니다.
- IAM 권한도 태그가 `true`인 인스턴스만 중지·시작할 수 있게 제한합니다.
- VPC 안에서 실행하므로 01-network `interface_endpoints`에 **`ec2`**가 있어야 합니다(없으면 plan에서 막힘).
- Lambda 코드: 이 폴더의 `src/weekend_stop.py`. 조합은 `weekend_stop.tf` (log group → role → Lambda → scheduler, SG는 `main.tf` 공용)

## EBS 자동 증설 (선택, 기본 꺼짐)

02-shared `ebs_auto_grow.enabled = true`면 사이트에 Lambda 하나를 만듭니다 (`ebs_grow.tf`, 코드 `src/ebs_grow.py`). 서버(ec2-<용도>, eksadm)에서 `root_auto_grow` 또는 `ebs_volumes[].auto_grow`를 켜면 볼륨마다 알람이 이 Lambda를 호출합니다.

```text
CloudWatch Agent (disk_used_percent, InstanceId·path) → 알람 <접두어>-alm-<용도>-ebsgrow-<root|장치>-01
  → Lambda: 볼륨 크기 늘림 → SSM: 파일시스템 확장 → 알람 OK로 되돌림 → SNS 알림 (02-shared 알림 토픽)
스케줄 (1시간마다) → ALARM 상태로 남은 증설 알람 다시 확인 (6시간 제한 대기, 늘린 뒤에도 높은 경우)
```

| 항목 | 내용 |
|---|---|
| 권한 | 태그 `EBS_AUTO_GROW = true`인 볼륨만 크기 변경, 같은 태그의 서버에만 SSM 명령 |
| 대상 정보 | 알람 설명에 `volume=… instance=… path=… max=… percent=… min=…` (Terraform이 넣음) |
| 제한 | 같은 볼륨은 6시간에 한 번 (AWS). LVM은 지원하지 않음 (파티션 + xfs / ext4) |
| 네트워크 | interface endpoint `ec2`, `ssm`, `monitoring` (+ 알림 시 `sns`)가 필요 (public 여부와 무관, 없으면 plan에서 막힘) |
| Terraform 크기 | 자동으로 늘어난 볼륨은 실제 크기가 tfvars보다 크면 실제 크기를 씀 (줄이려다 실패하지 않음) |
