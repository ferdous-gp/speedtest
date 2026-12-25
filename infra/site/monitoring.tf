# Logs, metrics, alarms, the two traffic stops and the dashboard.

locals {
  metric_namespace = var.name
  gigabyte         = 1000000000
  stop_server      = "arn:aws:automate:${var.region}:ec2:stop"

  # Counted from nginx's access log. LibreSpeed's log would count each request twice.
  log_metrics = {
    HealthyChecks       = "{ $.service = \"nginx\" && $.path = \"/healthz\" && $.client_address = \"127.0.0.1\" && $.status = 200 }"
    ServerErrors        = "{ $.service = \"nginx\" && $.path != \"/healthz\" && $.status >= 500 }"
    RateLimitedRequests = "{ $.service = \"nginx\" && $.status = 429 }"
  }

  # A period covers the time up to now and is checked every minute, so the daily
  # limits mean "the last 24 hours", not "since midnight".
  traffic_alarms = {
    warning = {
      gigabytes   = 50
      hours       = 24
      stops       = false
      description = "Over 50 GB sent in the last 24 hours."
    }
    daily-stop = {
      gigabytes   = 100
      hours       = 24
      stops       = true
      description = "Over 100 GB sent in the last 24 hours. The server is being stopped."
    }
    hourly-stop = {
      gigabytes   = 40
      hours       = 1
      stops       = true
      description = "Over 40 GB sent in the last hour. The server is being stopped."
    }
  }
}

resource "aws_cloudwatch_log_group" "site" {
  name              = "/${var.name}/site"
  retention_in_days = 14
}

resource "aws_cloudwatch_log_metric_filter" "site" {
  for_each = local.log_metrics

  name           = "${var.name}-${each.key}"
  log_group_name = aws_cloudwatch_log_group.site.name
  pattern        = each.value

  metric_transformation {
    name      = each.key
    namespace = local.metric_namespace
    value     = "1"
    unit      = "Count"
  }
}

resource "aws_sns_topic" "alerts" {
  name = "${var.name}-alerts"
}

# Nothing is delivered until the person confirms this by email, once.
resource "aws_sns_topic_subscription" "email" {
  topic_arn = aws_sns_topic.alerts.arn
  protocol  = "email"
  endpoint  = var.alert_email
}

resource "aws_cloudwatch_metric_alarm" "unhealthy" {
  alarm_name          = "${var.name}-unhealthy"
  alarm_description   = "No successful health check for 5 minutes. Expected after an automatic stop or during a server replacement."
  namespace           = local.metric_namespace
  metric_name         = "HealthyChecks"
  statistic           = "Sum"
  period              = 60
  evaluation_periods  = 5
  datapoints_to_alarm = 5
  comparison_operator = "LessThanThreshold"
  threshold           = 1
  treat_missing_data  = "breaching"
  alarm_actions       = [aws_sns_topic.alerts.arn]
  ok_actions          = [aws_sns_topic.alerts.arn]
}

resource "aws_cloudwatch_metric_alarm" "server_errors" {
  alarm_name          = "${var.name}-server-errors"
  alarm_description   = "5 or more HTTP 5xx replies a minute, in 3 of 5 minutes."
  namespace           = local.metric_namespace
  metric_name         = "ServerErrors"
  statistic           = "Sum"
  period              = 60
  evaluation_periods  = 5
  datapoints_to_alarm = 3
  comparison_operator = "GreaterThanOrEqualToThreshold"
  threshold           = 5
  treat_missing_data  = "notBreaching"
  alarm_actions       = [aws_sns_topic.alerts.arn]
}

resource "aws_cloudwatch_metric_alarm" "rate_limited" {
  alarm_name          = "${var.name}-rate-limited"
  alarm_description   = "100 or more HTTP 429 replies a minute for 5 minutes: abuse, or a limit that is too strict."
  namespace           = local.metric_namespace
  metric_name         = "RateLimitedRequests"
  statistic           = "Sum"
  period              = 60
  evaluation_periods  = 5
  datapoints_to_alarm = 5
  comparison_operator = "GreaterThanOrEqualToThreshold"
  threshold           = 100
  treat_missing_data  = "notBreaching"
  alarm_actions       = [aws_sns_topic.alerts.arn]
}

resource "aws_cloudwatch_metric_alarm" "traffic" {
  for_each = local.traffic_alarms

  alarm_name          = "${var.name}-traffic-${each.key}"
  alarm_description   = each.value.description
  namespace           = "AWS/EC2"
  metric_name         = "NetworkOut"
  dimensions          = { InstanceId = aws_instance.server.id }
  statistic           = "Sum"
  period              = each.value.hours * 3600
  evaluation_periods  = 1
  datapoints_to_alarm = 1
  comparison_operator = "GreaterThanThreshold"
  threshold           = each.value.gigabytes * local.gigabyte
  treat_missing_data  = "notBreaching"
  alarm_actions = concat(
    each.value.stops ? [local.stop_server] : [],
    [aws_sns_topic.alerts.arn],
  )
}

resource "aws_cloudwatch_dashboard" "site" {
  dashboard_name = var.name

  dashboard_body = jsonencode({
    widgets = [
      for index, widget in [
        { title = "Healthy checks a minute", metric = [local.metric_namespace, "HealthyChecks"], stat = "Sum", period = 60 },
        { title = "Server errors (5xx) a minute", metric = [local.metric_namespace, "ServerErrors"], stat = "Sum", period = 60 },
        { title = "Rate-limited requests (429) a minute", metric = [local.metric_namespace, "RateLimitedRequests"], stat = "Sum", period = 60 },
        { title = "Bytes sent a day", metric = ["AWS/EC2", "NetworkOut", "InstanceId", aws_instance.server.id], stat = "Sum", period = 86400 },
        { title = "CPU use, percent", metric = ["AWS/EC2", "CPUUtilization", "InstanceId", aws_instance.server.id], stat = "Average", period = 300 },
        { title = "CPU credits left", metric = ["AWS/EC2", "CPUCreditBalance", "InstanceId", aws_instance.server.id], stat = "Average", period = 300 },
        ] : {
        type   = "metric"
        x      = (index % 3) * 8
        y      = floor(index / 3) * 6
        width  = 8
        height = 6
        properties = {
          title   = widget.title
          metrics = [widget.metric]
          stat    = widget.stat
          period  = widget.period
          region  = var.region
          view    = "timeSeries"
        }
      }
    ]
  })
}
