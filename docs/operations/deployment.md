# Deployment

`scripts/deploy.sh` changes a real AWS account and costs about 19 USD a month plus traffic
[assumption]. It has never been run against AWS. It was tested only with stand-ins.

## Before the first deployment

1. Install the AWS command line tool, version 2, and sign in. Check the account with
   `aws sts get-caller-identity`.
2. Copy `infra/site/site.tfvars.example` to `infra/site/site.tfvars`. Fill in the account
   number and the email address for alarms. Git ignores this file.
3. Choose the server image. This lists the current one:

   ```bash
   aws ssm get-parameter --region us-east-1 --query Parameter.Value --output text \
     --name /aws/service/ami-amazon-linux-latest/al2023-ami-kernel-default-arm64
   ```

   Put it in `versions.env` as `SERVER_AMI_ID`.
4. Read and approve every entry in `docs/security/accepted-risks.md`.
5. If the account has never used CloudWatch to stop a server, `deploy.sh` stops and prints
   the one command that creates the AWS role for it [assumption].
6. Commit, then run `bash scripts/check.sh`. The checks count only for that exact commit. Changes
   in `aidlc/`, the workflow's own notes, do not count: they are in no image and not on the server.

The account needs a default VPC in the Region. `deploy.sh` checks this and stops if there is none.

## Deploy

```bash
bash scripts/deploy.sh
```

| Step | You type |
|---|---|
| Creates the image registry, the first time | `registry` |
| Uploads the two checked images; starts nothing | `push` |
| Shows the full plan and applies exactly that plan | `apply` |
| Starts the release and waits until it is healthy | |
| Checks the site from your computer and sends a test alarm | `received`, when the email is there |

AWS sends a "confirm subscription" email the first time. Alarms reach you only after you
confirm it.

The report is in `reports/deployments/`. An update is done when the last check passes. After a
first deployment, or a new server, two things are left: the stop test below, and
[the measurements](speed-measurement.md).

## Stop test: before you share the address

**Required after the first deployment and after each new server.** Until it passes, nothing
proves that the server stops by itself, so keep the address to yourself.

1. Set off the hourly alarm by hand. The server id is in the deployment report.

   ```bash
   aws cloudwatch set-alarm-state --region us-east-1 --state-value ALARM \
     --alarm-name speedtest-traffic-hourly-stop --state-reason "Stop test"
   ```

2. Check that the server stops within a few minutes. This must end with `stopped`:

   ```bash
   aws ec2 describe-instances --region us-east-1 --instance-ids <server id> \
     --query 'Reservations[0].Instances[0].State.Name' --output text
   ```

3. Check that the alarm email arrived. An "unhealthy" email follows about 5 minutes later.
4. Start the server with `bash scripts/start-server.sh`, then run `bash scripts/smoke-aws.sh`.
5. Write the date and the result in [the test results](../testing/results.md).

If the server does not stop, stop it by hand with `aws ec2 stop-instances`, and do not share
the address until the cause is fixed.

This proves that the alarm can stop the server. It does not prove how fast AWS measures real
traffic. **The budget stop stays unproven** until spending really reaches 50 USD, because AWS
offers no way that we know of to set it off by hand [assumption]. Its permissions follow
AWS's documentation: see [decision 6](../decisions/0006-budget-stop-permissions.md).

Keep the `state/` folder. It is Terraform's only record of what exists, git ignores it, and
without it the resources must be imported or removed by hand. Back it up somewhere private:
it holds your email address.

## Update the site

Commit the change, run the checks, run `deploy.sh`. The server moves to the new release and
goes back by itself if the new one is not healthy. Expect a few seconds of downtime.

A release holds the two images, the container settings (`docker/compose.server.yaml` and
`docker/compose.aws.yaml`) and the scripts in `scripts/server/`. The settings and scripts
travel inside the nginx image. Afterwards `deploy.sh` compares them on the server with the
release's commit. If they differ, the deployment has failed: run the same command again.

**These reach only a new server:**

| Change | What happens in a normal update |
|---|---|
| `startup.sh` | It is copied to the server, but does not run |
| Values in `/etc/speedtest/server.env` | They keep the value from when the server was made |
| Docker, Compose or Linux version in `versions.env` | `deploy.sh` stops before it changes the site. The images are already uploaded by then, which starts nothing |

## Update the system, every 3 months

Change `SERVER_AMI_ID`, `SERVER_OS_RELEASE`, `SERVER_DOCKER_PACKAGE` and the Compose version
in `versions.env`, commit, check and deploy. The plan then **replaces the server**: a few
minutes of downtime and a new certificate. `deploy.sh` refuses this while the release record
does not match what is running.

Change `SERVER_AMI_ID` every time. Without a new server image nothing would be replaced, so
`deploy.sh` stops and names the versions that differ. It also stops if the server does not
answer, because the versions are then unknown.

## If the first start fails

Connect with Session Manager (`aws ssm start-session --target <server id>`), read
`/var/log/cloud-init-output.log`, fix the cause, and run `sudo /opt/speedtest/startup.sh`
again. It is safe to repeat. Then run `bash scripts/smoke-aws.sh`.

### If the logs are the problem

| What you see | Cause |
|---|---|
| The start fails, and the log has `unknown log opt` | A wrong option in `docker/compose.aws.yaml` |
| The site works, but the check says that the test event did not reach CloudWatch, or the "unhealthy" email comes | CloudWatch refuses the logs. The containers start anyway |

Docker writes the second cause only in its own log:

```bash
sudo journalctl -u docker | grep 'log stream'
```

For example, "Failed to create log stream" with `ResourceNotFoundException` means that the log
group is missing, and `AccessDeniedException` that the server's role lacks a permission.

To find out whether anything else is wrong, start once without CloudWatch:

```bash
sudo env LOGS_FILE=none /opt/speedtest/update.sh
sudo docker logs speedtest-nginx-1
sudo docker logs speedtest-librespeed-1
```

**In this state the alarms that read the logs do not work.** "Unhealthy" goes off and stays on,
and server errors and refused requests raise no alarm. The traffic and budget stops do not
use the logs. To return to normal, fix the cause, run `sudo /opt/speedtest/update.sh` without
`LOGS_FILE`, and check with `bash scripts/smoke-aws.sh`.

## Remove everything

There is no script for this on purpose. It needs `terraform destroy` for `site`, then for
`registry` after deleting its images. Ask before doing it.
