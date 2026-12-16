variable "path" {
  description = "공통 CSV 파일 경로 (예: \"$${path.module}/src/databases.csv\"). 환경 파일은 같은 폴더의 <이름>.<환경>.csv"
  type        = string
}

variable "environment" {
  description = "환경 (dev, stg, prd). null이면 공통 파일만"
  type        = string
  default     = null
}

variable "environments" {
  description = "허용하는 환경 이름 (파일 이름 검사용)"
  type        = list(string)
  default     = ["dev", "stg", "prd"]
}

variable "label" {
  description = "오류 메시지에 보일 위치 (예: 03-database/src). null이면 폴더 경로"
  type        = string
  default     = null
}
