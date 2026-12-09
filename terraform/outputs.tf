output "instance_id" {
  value = aws_instance.node.id
}

output "public_ip" {
  value = aws_instance.node.public_ip
}

output "bucket" {
  value = aws_s3_bucket.backups.bucket
}

output "app_log_group" {
  value = aws_cloudwatch_log_group.app.name
}

output "alarm_app_down" {
  value = aws_cloudwatch_metric_alarm.app_down.alarm_name
}
