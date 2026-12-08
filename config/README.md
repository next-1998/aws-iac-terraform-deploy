# config — 사이트별 파이프라인 값

```
config/<사이트>/
  site.env           state 버킷, 실행 역할 (config/example/site.env 참고)
  policy.json        conftest 정책 값 (없으면 config/example/policy.json = 폐쇄망)
  <단계>.tfvars      단계 값. 단계 폴더의 terraform.tfvars(예시)를 복사해 실제 값으로 바꿈
```

- 파이프라인은 단계 폴더의 `terraform.tfvars`(예시)를 지우고 `config/<사이트>/<단계>.tfvars`만 씁니다. 빠진 값이 예시 값으로 들어가지 않도록 **전체를 복사**해서 고칩니다.
- `<단계>.tfvars`가 있는 단계만 그 사이트의 plan 대상입니다 (MR 자동 plan).
- `policy.json`의 `allow_public`: 01-network `enable_public = true` 사이트만 `true`.
- `example/`은 형식 예시입니다. 파이프라인 대상이 아닙니다.
- 이 repo(GitHub)는 공개입니다. 실제 사이트 폴더는 고객 GitLab에만 둡니다.
