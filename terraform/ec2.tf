data "aws_ssm_parameter" "al2023" {
  name = "/aws/service/ami-amazon-linux-latest/al2023-ami-kernel-default-x86_64"
}

resource "aws_instance" "node" {
  #checkov:skip=CKV_AWS_88:A public IP is needed for WireGuard; the security group admits only UDP 51820 from the VPN clients
  #checkov:skip=CKV_AWS_126:Detailed EC2 monitoring is billed; the CloudWatch agent already sends 60-second memory, disk and process metrics
  #checkov:skip=CKV2_AWS_41:An instance profile is attached (aws_iam_instance_profile.node); Checkov does not follow the reference
  ami                         = data.aws_ssm_parameter.al2023.value
  instance_type               = var.instance_type
  subnet_id                   = aws_subnet.public.id
  vpc_security_group_ids      = [aws_security_group.node.id]
  iam_instance_profile        = aws_iam_instance_profile.node.name
  associate_public_ip_address = true
  monitoring                  = false # basic 5-minute metrics; the agent adds 60-second ones where they matter
  ebs_optimized               = true

  # No key pair: shell access is SSM Session Manager only, logged and IAM-controlled.
  metadata_options {
    http_tokens                 = "required" # IMDSv2 only
    http_put_response_hop_limit = 1
    http_endpoint               = "enabled"
  }

  root_block_device {
    volume_type           = "gp3"
    volume_size           = 8
    encrypted             = true
    delete_on_termination = true
  }

  user_data_replace_on_change = true
  user_data = templatefile("${path.module}/../instance/cloud-init.yaml.tftpl", {
    bucket     = aws_s3_bucket.backups.bucket
    region     = var.region
    log_group  = aws_cloudwatch_log_group.app.name
    vpn_port   = var.vpn_port
    agent_json = file("${path.module}/../instance/cloudwatch-agent.json")
    app_py     = file("${path.module}/../instance/lantern_app.py")
    backup_sh  = file("${path.module}/../instance/lantern-backup.sh")
  })

  tags = { Name = "${var.name}-node" }

  depends_on = [aws_iam_role_policy_attachment.ssm, aws_s3_bucket_policy.backups]
}

# Recover the instance onto healthy hardware if the AWS system status check fails (host problem, not ours).
resource "aws_cloudwatch_metric_alarm" "system_recover" {
  alarm_name          = "${var.name}-system-check-recover"
  alarm_description   = "AWS host failure: recover the instance automatically"
  namespace           = "AWS/EC2"
  metric_name         = "StatusCheckFailed_System"
  dimensions          = { InstanceId = aws_instance.node.id }
  statistic           = "Maximum"
  period              = 60
  evaluation_periods  = 2
  threshold           = 1
  comparison_operator = "GreaterThanOrEqualToThreshold"
  alarm_actions       = ["arn:aws:automate:${var.region}:ec2:recover", aws_sns_topic.alarms.arn]
}
