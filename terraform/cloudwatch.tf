resource "aws_cloudwatch_log_group" "app" {
  #checkov:skip=CKV_AWS_158:Default CloudWatch Logs encryption; a KMS key would outlive the run
  #checkov:skip=CKV_AWS_338:Short retention on purpose: the rehearsal is gone in an hour
  name              = "/lantern/${var.name}/app"
  retention_in_days = 3
}

resource "aws_cloudwatch_log_group" "flow" {
  #checkov:skip=CKV_AWS_158:Default CloudWatch Logs encryption; a KMS key would outlive the run
  #checkov:skip=CKV_AWS_338:Short retention on purpose: the rehearsal is gone in an hour
  name              = "/lantern/${var.name}/vpc-rejects"
  retention_in_days = 3
}

resource "aws_sns_topic" "alarms" {
  #checkov:skip=CKV_AWS_26:Alarm notifications carry no sensitive data; SSE would need a KMS key that outlives the run
  name = "${var.name}-alarms"
}

resource "aws_sns_topic_subscription" "email" {
  count     = var.alarm_email == "" ? 0 : 1
  topic_arn = aws_sns_topic.alarms.arn
  protocol  = "email"
  endpoint  = var.alarm_email
}

locals {
  instance_dims = { InstanceId = aws_instance.node.id }
}

# The app is down when the agent's procstat count for it drops to zero. Missing data counts as breaching:
# if the agent itself stops reporting, nobody can vouch for the app either.
resource "aws_cloudwatch_metric_alarm" "app_down" {
  alarm_name          = "${var.name}-app-down"
  alarm_description   = "lantern-app process not running"
  namespace           = "Lantern"
  metric_name         = "procstat_lookup_pid_count"
  dimensions          = merge(local.instance_dims, { pattern = "lantern_app.py", pid_finder = "native" })
  statistic           = "Minimum"
  period              = 60
  evaluation_periods  = 1
  threshold           = 1
  comparison_operator = "LessThanThreshold"
  treat_missing_data  = "breaching"
  alarm_actions       = [aws_sns_topic.alarms.arn]
  ok_actions          = [aws_sns_topic.alarms.arn]
}

resource "aws_cloudwatch_metric_alarm" "disk" {
  alarm_name          = "${var.name}-root-disk-80"
  alarm_description   = "Root filesystem above 80%"
  namespace           = "Lantern"
  metric_name         = "disk_used_percent"
  dimensions          = merge(local.instance_dims, { path = "/", fstype = "xfs" })
  statistic           = "Maximum"
  period              = 60
  evaluation_periods  = 2
  threshold           = 80
  comparison_operator = "GreaterThanThreshold"
  treat_missing_data  = "missing"
  alarm_actions       = [aws_sns_topic.alarms.arn]
}

resource "aws_cloudwatch_metric_alarm" "memory" {
  alarm_name          = "${var.name}-memory-90"
  alarm_description   = "Memory above 90% for 5 minutes"
  namespace           = "Lantern"
  metric_name         = "mem_used_percent"
  dimensions          = local.instance_dims
  statistic           = "Average"
  period              = 60
  evaluation_periods  = 5
  threshold           = 90
  comparison_operator = "GreaterThanThreshold"
  treat_missing_data  = "missing"
  alarm_actions       = [aws_sns_topic.alarms.arn]
}

# Log-based alarm: count backup failures the backup script writes to the app log group.
resource "aws_cloudwatch_log_metric_filter" "backup_failed" {
  name           = "${var.name}-backup-failed"
  log_group_name = aws_cloudwatch_log_group.app.name
  pattern        = "\"BACKUP FAILED\""
  metric_transformation {
    name          = "backup_failures"
    namespace     = "Lantern"
    value         = "1"
    default_value = "0"
  }
}

resource "aws_cloudwatch_metric_alarm" "backup_failed" {
  alarm_name          = "${var.name}-backup-failed"
  alarm_description   = "A backup to S3 failed"
  namespace           = "Lantern"
  metric_name         = "backup_failures"
  statistic           = "Sum"
  period              = 60
  evaluation_periods  = 1
  threshold           = 1
  comparison_operator = "GreaterThanOrEqualToThreshold"
  treat_missing_data  = "notBreaching"
  alarm_actions       = [aws_sns_topic.alarms.arn]
}

locals {
  pid_metric  = ["Lantern", "procstat_lookup_pid_count", "InstanceId", aws_instance.node.id, "pattern", "lantern_app.py", "pid_finder", "native", { stat = "Minimum" }]
  disk_metric = ["Lantern", "disk_used_percent", "InstanceId", aws_instance.node.id, "path", "/", "fstype", "xfs", { stat = "Maximum" }]
  dashboard_alarms = [
    aws_cloudwatch_metric_alarm.app_down.arn,
    aws_cloudwatch_metric_alarm.disk.arn,
    aws_cloudwatch_metric_alarm.memory.arn,
    aws_cloudwatch_metric_alarm.backup_failed.arn,
    aws_cloudwatch_metric_alarm.system_recover.arn,
  ]
}

resource "aws_cloudwatch_dashboard" "this" {
  dashboard_name = var.name
  dashboard_body = jsonencode({
    widgets = [
      {
        type   = "metric"
        x      = 0
        y      = 0
        width  = 12
        height = 6
        properties = {
          title  = "CPU and memory"
          region = var.region
          stat   = "Average"
          period = 60
          metrics = [
            ["AWS/EC2", "CPUUtilization", "InstanceId", aws_instance.node.id],
            ["Lantern", "mem_used_percent", "InstanceId", aws_instance.node.id],
          ]
        }
      },
      {
        type   = "metric"
        x      = 12
        y      = 0
        width  = 12
        height = 6
        properties = {
          title   = "App process and root disk"
          region  = var.region
          period  = 60
          metrics = [local.pid_metric, local.disk_metric]
        }
      },
      {
        type   = "alarm"
        x      = 0
        y      = 6
        width  = 24
        height = 3
        properties = {
          title  = "Alarms"
          alarms = local.dashboard_alarms
        }
      },
      {
        type   = "log"
        x      = 0
        y      = 9
        width  = 24
        height = 6
        properties = {
          title  = "App log"
          region = var.region
          query  = "SOURCE '${aws_cloudwatch_log_group.app.name}' | fields @timestamp, @message | sort @timestamp desc | limit 50"
          view   = "table"
        }
      },
    ]
  })
}
