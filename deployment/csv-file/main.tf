############################################################
# 환경별 CSV 파일 고르기 (리소스 없음, 조회만)
#   <이름>.<환경>.csv가 있으면 그 파일, 없으면 <이름>.csv (공통)
#     예) src/databases.prd.csv → 없으면 src/databases.csv
#   환경은 공통 입력 environment (dev, stg, prd). 파이프라인은 ENV 값을 -var environment=로 넘김
#   같은 폴더에 <이름>.<정해진 환경·example이 아닌 값>.csv가 있으면 (예: 오타 databases.prod.csv) 출력 content에서 plan을 막음
############################################################

locals {
  dir  = dirname(var.path)
  stem = trimsuffix(basename(var.path), ".csv")

  env_path = var.environment == null ? null : "${local.dir}/${local.stem}.${var.environment}.csv"
  use_env  = local.env_path != null && fileexists(coalesce(local.env_path, var.path))
  chosen   = local.use_env ? local.env_path : var.path
  exists   = local.use_env || fileexists(var.path)

  # 같은 이름의 다른 파일: 가운데 값이 환경(dev·stg·prd) 또는 example이어야 함
  allowed  = concat(var.environments, ["example"])
  siblings = [for f in fileset(local.dir, "${local.stem}.*.csv") : trimsuffix(trimprefix(f, "${local.stem}."), ".csv")]
  unknown  = sort([for m in local.siblings : "${local.stem}.${m}.csv" if !contains(local.allowed, m)])
}
