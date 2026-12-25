mock_provider "aws" {
  mock_resource "aws_codecommit_repository" {
    defaults = {
      arn            = "arn:aws:codecommit:us-east-1:123456789012:speedtest"
      clone_url_http = "https://git-codecommit.us-east-1.amazonaws.com/v1/repos/speedtest"
    }
  }
  mock_resource "aws_cloudwatch_log_group" {
    defaults = { arn = "arn:aws:logs:us-east-1:123456789012:log-group:/speedtest/checks" }
  }
  mock_resource "aws_iam_role" {
    defaults = { arn = "arn:aws:iam::123456789012:role/speedtest-checks" }
  }
}

variables {
  aws_account_id = "123456789012"
}

run "checks_run_on_a_small_arm_machine" {
  command = plan

  assert {
    condition = (
      aws_codebuild_project.checks.environment[0].type == "ARM_CONTAINER" &&
      aws_codebuild_project.checks.environment[0].compute_type == "BUILD_GENERAL1_SMALL" &&
      aws_codebuild_project.checks.environment[0].privileged_mode
    )
    error_message = "The checks need a small ARM machine that can run Docker."
  }

  assert {
    condition     = can(regex(":[0-9.]+-[0-9]{2}\\.[0-9]{2}\\.[0-9]{2}$", aws_codebuild_project.checks.environment[0].image))
    error_message = "The build image must have a dated tag."
  }
}

run "it_reads_main_and_runs_the_checks" {
  command = plan

  assert {
    condition = (
      aws_codebuild_project.checks.source[0].type == "CODECOMMIT" &&
      aws_codebuild_project.checks.source[0].buildspec == "buildspec.yml" &&
      aws_codebuild_project.checks.source_version == "refs/heads/main"
    )
    error_message = "The project must read main and use buildspec.yml."
  }
}

run "the_role_can_only_read_code_and_write_its_log" {
  command = apply

  assert {
    condition = toset(flatten([
      for s in jsondecode(aws_iam_role_policy.checks.policy).Statement : s.Action
    ])) == toset(["codecommit:GitPull", "logs:CreateLogStream", "logs:PutLogEvents"])
    error_message = "The role must not be able to do anything else."
  }

  assert {
    condition = toset([for s in jsondecode(aws_iam_role_policy.checks.policy).Statement : s.Resource]) == toset([
      "arn:aws:codecommit:us-east-1:123456789012:speedtest",
      "arn:aws:logs:us-east-1:123456789012:log-group:/speedtest/checks:*",
    ])
    error_message = "The role must be limited to this repository and this log."
  }

  assert {
    condition = (
      jsondecode(aws_iam_role.checks.assume_role_policy).Statement[0].Condition.StringEquals["aws:SourceArn"] ==
      "arn:aws:codebuild:us-east-1:123456789012:project/speedtest-checks"
    )
    error_message = "Only this project may use the role."
  }
}

run "logs_are_kept_for_14_days" {
  command = plan

  assert {
    condition     = aws_cloudwatch_log_group.checks.retention_in_days == 14
    error_message = "Logs must be kept for 14 days."
  }
}

run "bad_values_are_refused" {
  command = plan

  variables {
    aws_account_id = "not-an-account"
    compute_type   = "HUGE"
  }

  expect_failures = [var.aws_account_id, var.compute_type]
}
