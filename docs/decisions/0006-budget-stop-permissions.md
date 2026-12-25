# 6. What the budget stop may do

Status: accepted with the build plan, 2026-12-25

## Context

At 50 USD, AWS Budgets takes on a role of ours and runs AWS's document `AWS-StopEC2Instance`.
The role had been written without a test on AWS, so it was compared with AWS's documentation
on 2026-12-25. It lacked two permissions, and the stop would probably have been refused.

AWS checks `ssm:StartAutomationExecution` against three kinds of resource: the document, the
automation definition and the automation execution. The role named only the definition.

## Decision

The role has exactly these permissions:

| Permission | For |
|---|---|
| `ec2:StopInstances` | This server only |
| `ec2:DescribeInstanceStatus` | Everything, because AWS cannot limit it. Read-only |
| `ssm:StartAutomationExecution` | The document and definition `AWS-StopEC2Instance`, and executions in our account |

A Terraform test compares the role with this list.

Sources:
[AWS's own policy for budget actions](https://docs.aws.amazon.com/aws-managed-policy/latest/reference/AWSBudgetsActions_RolePolicyForResourceAdministrationWithSSM.html),
[permissions of Systems Manager](https://docs.aws.amazon.com/service-authorization/latest/reference/list_awssystemsmanager.html),
[roles for budget actions](https://docs.aws.amazon.com/cost-management/latest/userguide/budgets-action-role.html).

## Consequences

- The budget stop is still **not proven**. Only real spending of 50 USD can show it.
- Security: the role can stop this server and nothing else. Only AWS Budgets, acting for our
  own account, can use it.

## Alternatives rejected

- Using AWS's own policy: it may also start and stop every server and database in the account.
