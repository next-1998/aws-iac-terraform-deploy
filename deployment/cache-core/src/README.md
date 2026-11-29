# cache-core SG 규칙

캐시마다 `src/<name>.sg_rules.csv` 파일로 설계 때 정한 접근 규칙을 넣습니다 (예: `cache-session.sg_rules.csv`). 파일이 없으면 추가 규칙이 없습니다.

- 기본 규칙(코드): 캐시 포트 ← 태그 `Access-cache` 서브넷 대역 + `allowed_cidrs`. 아웃바운드 없음
- CSV의 `sg` 열은 `cache`만 씁니다. 형식은 module repo `module/_sg_rules_csv/README.md` (EC2·RDS SG 규칙 CSV와 같음)
- 같은 규칙이 기본 규칙과 겹치거나 SG 규칙 한도(60)를 넘으면 plan에서 막습니다
- 예제: `sg_rules.example.csv` (적용되지 않음)
