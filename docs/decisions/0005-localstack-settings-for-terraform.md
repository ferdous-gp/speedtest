# 5. What the emulator run leaves out

Status: made while building, 2026-12-25. Please check it.

## Context

LocalStack 4.14.0 without an account does not offer ECR or AWS Budgets. It also answers with
an error when Terraform reads an alarm that has tags.

## Decision

Two Terraform variables exist for the emulator: `enable_budget=false` leaves the budget out,
and an empty `tags` map leaves the labels out. The emulator test names everything it could not
test, and fails if LocalStack starts to offer one of these services.

## Consequences

- 25 resources are created, compared and destroyed on the emulator, including all six alarms.
- The registry, the budget with its stop, and the tags are checked only by `terraform validate`,
  `tflint` and tests with a mocked AWS.
- Security: `deploy.sh` never sets either variable, so a deployment always has the budget.

## Alternatives rejected

- Leaving out the alarms: they matter much more than the labels.
- Another emulator or version: the plan fixes this one.
