output "collection_endpoint" {
  value = aws_opensearchserverless_collection.this.collection_endpoint
}

output "dashboard_endpoint" {
  value = aws_opensearchserverless_collection.this.dashboard_endpoint
}

output "aoss_endpoint_type" {
  value = var.aoss_endpoint_type
}

output "client_instance_id" {
  description = "Session Manager로 접속해 sudo cat /var/log/poc-result.log"
  value       = aws_instance.client.id
}

output "test_cwlogs" {
  value = var.test_cwlogs
}

output "backup_bucket" {
  value = aws_s3_bucket.backup.id
}

output "firehose_streams" {
  value = { for k, s in aws_kinesis_firehose_delivery_stream.this : k => s.name }
}
