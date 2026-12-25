output "public_address" {
  description = "Address of the site."
  value       = aws_eip.server.public_ip
}

output "instance_id" {
  description = "The server."
  value       = aws_instance.server.id
}

output "log_group" {
  description = "Where the containers' logs go."
  value       = aws_cloudwatch_log_group.site.name
}

output "release_parameter" {
  description = "Release record in Parameter Store."
  value       = aws_ssm_parameter.release.name
}

output "alarm_names" {
  description = "All alarms."
  value = concat(
    [
      aws_cloudwatch_metric_alarm.unhealthy.alarm_name,
      aws_cloudwatch_metric_alarm.server_errors.alarm_name,
      aws_cloudwatch_metric_alarm.rate_limited.alarm_name,
    ],
    [for alarm in aws_cloudwatch_metric_alarm.traffic : alarm.alarm_name],
  )
}
