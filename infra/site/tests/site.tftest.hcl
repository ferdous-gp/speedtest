# AWS is mocked: these tests check what the code asks for, not how AWS answers.
mock_provider "aws" {
  mock_data "aws_subnets" {
    defaults = { ids = ["subnet-0b", "subnet-0a"] }
  }
  mock_resource "aws_eip" {
    defaults = { public_ip = "203.0.113.10" }
  }
  mock_resource "aws_iam_role" {
    defaults = { arn = "arn:aws:iam::123456789012:role/mock" }
  }
  mock_resource "aws_cloudwatch_log_group" {
    defaults = { arn = "arn:aws:logs:us-east-1:123456789012:log-group:/speedtest/site" }
  }
  mock_resource "aws_sns_topic" {
    defaults = { arn = "arn:aws:sns:us-east-1:123456789012:speedtest-alerts" }
  }
  mock_resource "aws_ssm_parameter" {
    defaults = { arn = "arn:aws:ssm:us-east-1:123456789012:parameter/speedtest/release" }
  }
  mock_resource "aws_instance" {
    defaults = {
      id  = "i-0123456789abcdef0"
      arn = "arn:aws:ec2:us-east-1:123456789012:instance/i-0123456789abcdef0"
    }
  }
}

variables {
  aws_account_id         = "123456789012"
  alert_email            = "alerts@example.com"
  ami_id                 = "ami-0123456789abcdef0"
  server_os_release      = "2023.1.20990101"
  server_docker_package  = "docker-1.2.3-1.amzn2023"
  server_compose_version = "v1.2.3"
  server_compose_sha256  = "0000000000000000000000000000000000000000000000000000000000000000"
  release_id             = "0123abc"
  nginx_image            = "123456789012.dkr.ecr.us-east-1.amazonaws.com/speedtest/nginx@sha256:1111111111111111111111111111111111111111111111111111111111111111"
  librespeed_image       = "123456789012.dkr.ecr.us-east-1.amazonaws.com/speedtest/librespeed@sha256:2222222222222222222222222222222222222222222222222222222222222222"
}

run "one_small_locked_down_server" {
  assert {
    condition     = aws_instance.server.instance_type == "t4g.small" && aws_instance.server.subnet_id == "subnet-0a"
    error_message = "There must be one t4g.small in a public default subnet."
  }

  assert {
    condition = (
      aws_instance.server.metadata_options[0].http_tokens == "required" &&
      aws_instance.server.metadata_options[0].http_put_response_hop_limit == 1
    )
    error_message = "IMDSv2 with a hop limit of 1 keeps containers away from the server's credentials."
  }

  assert {
    condition = (
      aws_instance.server.root_block_device[0].encrypted &&
      aws_instance.server.root_block_device[0].volume_type == "gp3" &&
      aws_instance.server.root_block_device[0].volume_size == 10
    )
    error_message = "The disk must be an encrypted 10 GB gp3 volume."
  }

  assert {
    condition     = aws_instance.server.credit_specification[0].cpu_credits == "standard"
    error_message = "CPU credits must be 'standard', so extra credits are never charged."
  }

  assert {
    condition = (
      aws_eip_association.server.instance_id == aws_instance.server.id &&
      output.public_address == "203.0.113.10"
    )
    error_message = "The Elastic IP must point at the server."
  }
}

run "only_web_ports_are_open" {
  assert {
    condition     = toset([for r in aws_vpc_security_group_ingress_rule.web : "${r.ip_protocol}/${r.from_port}-${r.to_port}"]) == toset(["tcp/80-80", "tcp/443-443"])
    error_message = "Only TCP 80 and 443 may be open."
  }
}

run "startup_data_fits_and_is_complete" {
  # AWS accepts at most 16 KB, counted before base64.
  assert {
    condition     = length(aws_instance.server.user_data_base64) * 3 / 4 < 16384
    error_message = "The startup data is too large for AWS."
  }

  assert {
    condition = alltrue([
      for line in [
        "PUBLIC_ADDRESS=203.0.113.10",
        "SERVER_DOCKER_PACKAGE=docker-1.2.3-1.amzn2023",
        "REGISTRY=123456789012.dkr.ecr.us-east-1.amazonaws.com",
        "LOG_GROUP=/speedtest/site",
        "RELEASE_PARAMETER=/speedtest/release",
      ] : contains(split("\n", local.startup_data), line)
    ])
    error_message = "The startup data misses a setting."
  }

  assert {
    condition = (
      aws_instance.server.user_data_base64 == base64gzip(local.startup_data) &&
      alltrue([
        for path in [
          "scripts/server/startup.sh", "scripts/server/update.sh", "scripts/server/certificate.sh",
          "scripts/server/renew-certificate.sh", "docker/compose.server.yaml", "docker/compose.aws.yaml",
        ] :
        strcontains(local.startup_data, "<<'END_OF_SPEEDTEST_FILE'\n${file("../../${path}")}END_OF_SPEEDTEST_FILE\n")
      ])
    )
    error_message = "The server must receive all six files exactly as they are, like the copies in the nginx image."
  }
}

run "server_role_is_limited" {
  assert {
    condition = alltrue([
      for s in jsondecode(aws_iam_role_policy.server.policy).Statement :
      s.Resource != "*" || s.Action == "ecr:GetAuthorizationToken"
    ])
    error_message = "Only the registry sign-in may apply to every resource."
  }

  assert {
    condition = toset(flatten([
      for s in jsondecode(aws_iam_role_policy.server.policy).Statement : s.Action
      ])) == toset([
      "logs:CreateLogStream", "logs:PutLogEvents", "ecr:BatchCheckLayerAvailability", "ecr:BatchGetImage",
      "ecr:GetDownloadUrlForLayer", "ecr:GetAuthorizationToken", "ssm:GetParameter"
    ])
    error_message = "The server's permissions changed."
  }

  assert {
    condition     = aws_iam_role_policy_attachment.session_manager.policy_arn == "arn:aws:iam::aws:policy/AmazonSSMManagedInstanceCore"
    error_message = "Session Manager is the only way in."
  }
}

run "logs_and_health_alarm" {
  assert {
    condition     = aws_cloudwatch_log_group.site.retention_in_days == 14
    error_message = "Logs must be kept for 14 days."
  }

  assert {
    condition = (
      aws_cloudwatch_metric_alarm.unhealthy.treat_missing_data == "breaching" &&
      aws_cloudwatch_metric_alarm.unhealthy.evaluation_periods * aws_cloudwatch_metric_alarm.unhealthy.period == 300
    )
    error_message = "Silence for 5 minutes must count as unhealthy."
  }

  assert {
    condition     = length(output.alarm_names) == 6
    error_message = "There must be six alarms."
  }
}

run "traffic_alarms_match_the_plan" {
  assert {
    condition = {
      for key, a in aws_cloudwatch_metric_alarm.traffic : key => [
        a.metric_name, a.statistic, a.period, a.threshold, a.evaluation_periods,
        a.treat_missing_data, a.comparison_operator
      ]
      } == {
      warning     = ["NetworkOut", "Sum", 86400, 50000000000, 1, "notBreaching", "GreaterThanThreshold"]
      daily-stop  = ["NetworkOut", "Sum", 86400, 100000000000, 1, "notBreaching", "GreaterThanThreshold"]
      hourly-stop = ["NetworkOut", "Sum", 3600, 40000000000, 1, "notBreaching", "GreaterThanThreshold"]
    }
    error_message = "A traffic alarm differs from the approved table."
  }

  assert {
    condition = alltrue([
      for key, a in aws_cloudwatch_metric_alarm.traffic :
      contains(a.alarm_actions, "arn:aws:automate:us-east-1:ec2:stop") == (key != "warning") &&
      contains(a.alarm_actions, aws_sns_topic.alerts.arn) &&
      a.dimensions["InstanceId"] == aws_instance.server.id
    ])
    error_message = "Both stop alarms must stop this server, and all must send an email."
  }
}

run "budget_stops_the_server" {
  assert {
    condition = (
      aws_budgets_budget.monthly[0].limit_amount == "50" &&
      aws_budgets_budget_action.stop[0].approval_model == "AUTOMATIC" &&
      aws_budgets_budget_action.stop[0].action_threshold[0].action_threshold_value == 100 &&
      one(aws_budgets_budget_action.stop[0].definition[0].ssm_action_definition[0].instance_ids) == aws_instance.server.id
    )
    error_message = "The budget must stop the server at 50 USD without waiting for a person."
  }

  assert {
    condition = alltrue([
      for s in jsondecode(aws_iam_role_policy.budget[0].policy).Statement :
      s.Resource == aws_instance.server.arn if s.Action == "ec2:StopInstances"
    ])
    error_message = "The budget role may stop this server only."
  }

  # As in AWS's own policy for budget actions, but for stopping a server only.
  assert {
    condition = {
      for s in jsondecode(aws_iam_role_policy.budget[0].policy).Statement : s.Action => toset(flatten([s.Resource]))
      } == {
      "ec2:StopInstances"          = toset([aws_instance.server.arn])
      "ec2:DescribeInstanceStatus" = toset(["*"])
      "ssm:StartAutomationExecution" = toset([
        "arn:aws:ssm:us-east-1:*:document/AWS-StopEC2Instance",
        "arn:aws:ssm:us-east-1:*:automation-definition/AWS-StopEC2Instance:*",
        "arn:aws:ssm:us-east-1:123456789012:automation-execution/*",
      ])
    }
    error_message = "The budget role lacks a permission that AWS documents for the stop, or has one too many."
  }
}

run "budget_can_be_left_out_for_the_emulator" {
  command = plan

  variables {
    enable_budget = false
  }

  assert {
    condition     = length(aws_budgets_budget.monthly) + length(aws_budgets_budget_action.stop) + length(aws_iam_role.budget) == 0
    error_message = "No budget resource may be created."
  }
}

run "bad_values_are_refused" {
  command = plan

  variables {
    ami_id      = ""
    nginx_image = "speedtest/nginx:latest"
    alert_email = "nobody"
  }

  expect_failures = [var.ami_id, var.nginx_image, var.alert_email]
}
