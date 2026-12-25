# The code's home in AWS, and a CodeBuild project that runs scripts/check.sh on it.
# Nothing starts by itself. The project cannot deploy: its role can only read this
# repository and write its own log.

locals {
  project_name = "${var.name}-checks"
  project_arn  = "arn:aws:codebuild:${var.region}:${var.aws_account_id}:project/${local.project_name}"
  # AWS's own ARM image, by its dated tag. CodeBuild does not take a digest here.
  build_image = "aws/codebuild/amazonlinux-aarch64-standard:4.0-26.12.12"
}

resource "aws_codecommit_repository" "code" {
  repository_name = var.name
  description     = "Speed test site"
  default_branch  = "main"

  # It may be the only copy of the code outside the person's computer.
  lifecycle {
    prevent_destroy = true
  }
}

resource "aws_cloudwatch_log_group" "checks" {
  name              = "/${var.name}/checks"
  retention_in_days = 14
}

resource "aws_iam_role" "checks" {
  name = local.project_name

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Action    = "sts:AssumeRole"
      Principal = { Service = "codebuild.amazonaws.com" }
      Condition = {
        StringEquals = {
          "aws:SourceAccount" = var.aws_account_id
          "aws:SourceArn"     = local.project_arn
        }
      }
    }]
  })
}

resource "aws_iam_role_policy" "checks" {
  name = "read-code-write-log"
  role = aws_iam_role.checks.id

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Sid      = "ReadTheCode"
        Effect   = "Allow"
        Action   = "codecommit:GitPull"
        Resource = aws_codecommit_repository.code.arn
      },
      {
        Sid      = "WriteTheLog"
        Effect   = "Allow"
        Action   = ["logs:CreateLogStream", "logs:PutLogEvents"]
        Resource = "${aws_cloudwatch_log_group.checks.arn}:*"
      },
    ]
  })
}

resource "aws_codebuild_project" "checks" {
  name          = local.project_name
  description   = "Runs scripts/check.sh. Started by hand."
  service_role  = aws_iam_role.checks.arn
  build_timeout = 45

  source {
    type            = "CODECOMMIT"
    location        = aws_codecommit_repository.code.clone_url_http
    buildspec       = "buildspec.yml"
    git_clone_depth = 0
  }
  source_version = "refs/heads/main"

  environment {
    type         = "ARM_CONTAINER"
    image        = local.build_image
    compute_type = var.compute_type
    # The checks build images and start containers, which needs this.
    privileged_mode = true
  }

  artifacts {
    type = "NO_ARTIFACTS"
  }

  logs_config {
    cloudwatch_logs {
      group_name = aws_cloudwatch_log_group.checks.name
    }
  }
}
