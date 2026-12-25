mock_provider "aws" {}

variables {
  aws_account_id = "123456789012"
}

run "two_repositories" {
  command = plan

  assert {
    condition     = toset([for r in aws_ecr_repository.image : r.name]) == toset(["speedtest/nginx", "speedtest/librespeed"])
    error_message = "There must be exactly one repository for each image."
  }
}

run "tags_cannot_be_changed" {
  command = plan

  assert {
    condition     = alltrue([for r in aws_ecr_repository.image : r.image_tag_mutability == "IMMUTABLE"])
    error_message = "A pushed tag must never point at another image later."
  }
}

run "images_are_scanned" {
  command = plan

  assert {
    condition     = alltrue([for r in aws_ecr_repository.image : r.image_scanning_configuration[0].scan_on_push])
    error_message = "Images must be scanned when they are pushed."
  }
}

run "last_five_images_are_kept" {
  command = plan

  assert {
    condition = alltrue([
      for p in aws_ecr_lifecycle_policy.keep_last_five :
      jsondecode(p.policy).rules[0].selection.countNumber == 5 &&
      jsondecode(p.policy).rules[0].selection.countType == "imageCountMoreThan" &&
      jsondecode(p.policy).rules[0].selection.tagStatus == "any" &&
      jsondecode(p.policy).rules[0].action.type == "expire"
    ])
    error_message = "Each repository must keep its last 5 images."
  }

  assert {
    condition     = length(aws_ecr_lifecycle_policy.keep_last_five) == 2
    error_message = "Both repositories need the rule."
  }
}

run "wrong_account_id_is_refused" {
  command = plan

  variables {
    aws_account_id = "not-an-account"
  }

  expect_failures = [var.aws_account_id]
}
