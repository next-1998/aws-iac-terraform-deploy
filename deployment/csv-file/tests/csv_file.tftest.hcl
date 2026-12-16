# 환경별 CSV 고르기 (fixtures/: items.csv, items.prd.csv, items.example.csv, only.dev.csv, typo.csv, typo.prod.csv)

run "env_file_first" {
  command = plan
  variables {
    path        = "tests/fixtures/items.csv"
    environment = "prd"
  }
  assert {
    condition     = output.file == "items.prd.csv" && strcontains(output.content, "prd")
    error_message = "환경 파일이 있으면 그 파일"
  }
}

run "falls_back_to_common" {
  command = plan
  variables {
    path        = "tests/fixtures/items.csv"
    environment = "dev"
  }
  assert {
    condition     = output.file == "items.csv" && strcontains(output.content, "base")
    error_message = "환경 파일이 없으면 공통 파일"
  }
}

run "no_environment_common_only" {
  command = plan
  variables {
    path = "tests/fixtures/items.csv"
  }
  assert {
    condition     = output.file == "items.csv"
    error_message = "environment null이면 공통 파일"
  }
}

run "env_file_without_common" {
  command = plan
  variables {
    path        = "tests/fixtures/only.csv"
    environment = "dev"
  }
  assert {
    condition     = output.file == "only.dev.csv"
    error_message = "공통 파일이 없어도 환경 파일은 씀"
  }
}

run "none_is_empty" {
  command = plan
  variables {
    path        = "tests/fixtures/only.csv"
    environment = "prd"
  }
  assert {
    condition     = output.file == null && output.content == ""
    error_message = "둘 다 없으면 빈 내용"
  }
}

run "missing_dir_is_empty" {
  command = plan
  variables {
    path        = "tests/nope/x.csv"
    environment = "prd"
  }
  assert {
    condition     = output.content == ""
    error_message = "폴더가 없어도 빈 내용"
  }
}

run "reject_unknown_env_file" {
  command = plan
  variables {
    path        = "tests/fixtures/typo.csv"
    environment = "prd"
  }
  expect_failures = [output.content]
}
