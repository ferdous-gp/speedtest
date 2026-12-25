# Monthly spending limit. It counts the whole AWS account, not only this server.

locals {
  monthly_budget_usd = 50
  budget_count       = var.enable_budget ? 1 : 0
}

resource "aws_budgets_budget" "monthly" {
  count = local.budget_count

  name         = "${var.name}-monthly"
  budget_type  = "COST"
  limit_amount = tostring(local.monthly_budget_usd)
  limit_unit   = "USD"
  time_unit    = "MONTHLY"

  notification {
    comparison_operator        = "GREATER_THAN"
    notification_type          = "ACTUAL"
    threshold                  = 80
    threshold_type             = "PERCENTAGE"
    subscriber_email_addresses = [var.alert_email]
  }

  notification {
    comparison_operator        = "GREATER_THAN"
    notification_type          = "ACTUAL"
    threshold                  = 100
    threshold_type             = "PERCENTAGE"
    subscriber_email_addresses = [var.alert_email]
  }
}

resource "aws_iam_role" "budget" {
  count = local.budget_count

  name        = "${var.name}-budget-stop"
  description = "Lets AWS Budgets stop the speed test server, and nothing else."

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Action    = "sts:AssumeRole"
      Principal = { Service = "budgets.amazonaws.com" }
      Condition = { StringEquals = { "aws:SourceAccount" = var.aws_account_id } }
    }]
  })
}

resource "aws_iam_role_policy" "budget" {
  count = local.budget_count

  name = "stop-server"
  role = aws_iam_role.budget[0].id

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Sid      = "StopThisServer"
        Effect   = "Allow"
        Action   = "ec2:StopInstances"
        Resource = aws_instance.server.arn
      },
      {
        # AWS does not allow this read-only action to be limited to one server.
        Sid      = "CheckServerState"
        Effect   = "Allow"
        Action   = "ec2:DescribeInstanceStatus"
        Resource = "*"
      },
      {
        # AWS checks this action against all three kinds of resource. AWS owns the
        # document, so it has no account number of ours. See decision record 6.
        Sid    = "RunStopDocument"
        Effect = "Allow"
        Action = "ssm:StartAutomationExecution"
        Resource = [
          "arn:aws:ssm:${var.region}:*:document/AWS-StopEC2Instance",
          "arn:aws:ssm:${var.region}:*:automation-definition/AWS-StopEC2Instance:*",
          "arn:aws:ssm:${var.region}:${var.aws_account_id}:automation-execution/*",
        ]
      },
    ]
  })
}

resource "aws_budgets_budget_action" "stop" {
  count = local.budget_count

  budget_name        = aws_budgets_budget.monthly[0].name
  action_type        = "RUN_SSM_DOCUMENTS"
  approval_model     = "AUTOMATIC"
  notification_type  = "ACTUAL"
  execution_role_arn = aws_iam_role.budget[0].arn

  action_threshold {
    action_threshold_type  = "PERCENTAGE"
    action_threshold_value = 100
  }

  definition {
    ssm_action_definition {
      action_sub_type = "STOP_EC2_INSTANCES"
      instance_ids    = [aws_instance.server.id]
      region          = var.region
    }
  }

  subscriber {
    address           = var.alert_email
    subscription_type = "EMAIL"
  }

  depends_on = [aws_iam_role_policy.budget]
}
