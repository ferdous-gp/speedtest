# Handover: superseded by [CURRENT-STATUS.md](CURRENT-STATUS.md)

Written: 2026-12-25, 12:03 (UTC+6), and kept as a record of that moment. Go by `CURRENT-STATUS.md`.

## In short

The speed test site is built and works on this computer. The fixes for all five review findings
are written. What is left of this stage is the last test run, a new review and your approval.

**Nothing is deployed, committed or pushed. No AWS account was contacted.**

## To resume

1. Start OrbStack or Docker Desktop.
2. Open Claude Code in this folder and type `/aidlc`. It continues at Code Generation.
3. Say: "Read docs/progress/HANDOVER.md and continue."

## What the project is

A public LibreSpeed v6.3.3 site for one EC2 server (t4g.small, us-east-1) with an Elastic IP and
a self-signed certificate. Each visitor is rate limited and no results are stored. Everything is
tested with Docker and LocalStack before AWS. Start with `README.md` and
`docs/architecture/overview.md`.

## Where the work stands

Stage 6 of 12, Code Generation. The plan has 30 steps:

| Steps | State |
|---|---|
| 1 to 22: the site, AWS setup, scripts, tests, documents | Built. Their boxes look empty because reopening the plan cleared them. **Do not build them again.** Tick them after the last test run passes |
| 23 to 26: a deploy also updates the server's own scripts and container settings | Built and tested |
| 27: CloudWatch log settings tested | Built and tested |
| 28: speed figure for one visitor corrected | Done |
| 29: budget permissions compared with AWS's documentation, stop test added to the first deployment | Done |
| 30: all checks in the project **and** in a clean copy, results written down | **Not finished** |

The plan is `aidlc/spaces/default/intents/261224-librespeed-aws/construction/code-generation/code-generation-plan.md`.

## Test runs

| Run of `bash scripts/check.sh` | Result |
|---|---|
| Project folder, finished 11:55 | All 12 checks passed. Report: `reports/check-report.md` |
| Clean copy in `.work/clean-copy/`, started 11:58 | Still running at 12:03. Checks 1 to 9 were done and check 10 was running |

`docs/testing/results.md` still has the figures from before the fixes. Step 30 updates it.

## What to do next

1. Look for `.work/clean-copy/reports/check-report.md`. If it is missing or does not say "all
   checks passed", delete `.work/clean-copy/`, make a new copy without `.git`, `.work`, `reports`
   and `state`, and run `bash scripts/check.sh` in it. It takes about 9 minutes.
2. Finish Step 30: write both runs into `docs/testing/results.md`, update `CURRENT-STATUS.md`,
   tick the boxes and delete the clean copy.
3. Update `code-summary.md` in the plan's folder. It still describes the first build. Check
   `traceability.json` beside it.
4. Have the fixes reviewed again. The first review is `reviews/review-01.md` in the same folder.
5. Approve the stage, or ask for changes.

After that: Build and Test, CI Pipeline, Deployment Pipeline, Environment Provisioning,
Deployment Execution and Observability Setup.

## Decisions waiting for you

1. Approve Code Generation, after the new review.
2. Approve or refuse each of the 9 risks in `docs/security/accepted-risks.md`. None is approved,
   and `scripts/deploy.sh` refuses to run until all are.
3. Make the first commit. It happens only when you ask for it. Then run the checks again,
   because they count only for a commit.
4. Before the first deployment, choose `SERVER_AMI_ID` in `versions.env` (now empty) and fill in
   `infra/site/site.tfvars`. Every deployment needs your approval. The estimated cost is about
   19 USD a month plus traffic [assumption].

## Not proven yet

- **Only real AWS can show these:** the server start and 5 minute recovery, 100 Mbit/s over the
  internet, the automatic stops, the emails, Session Manager, the image registry and Parameter Store.
- **LocalStack could not create** the image registry or the budget, and fails on resource tags.
- **Safari** has not been checked. Use `docs/testing/safari-checklist.md`.

## Useful commands

| Command | Does |
|---|---|
| `bash scripts/local.sh start` | Starts the site at `https://127.0.0.1:8453`. The browser warns about the certificate |
| `bash scripts/local.sh stop` | Stops it |
| `bash scripts/check.sh` | Runs all 12 checks, about 9 minutes |

Do not run `scripts/deploy.sh`, `scripts/smoke-aws.sh` or `scripts/start-server.sh` until you want
to work on the real AWS account.

## Good to know

- If the session was closed during a test, containers named `speedtest-check-*` may be left over.
  They belong to this project and can be removed.
- The `n8n-b2b-assistant-*` containers belong to another project. Leave them alone, and do not use
  `docker system prune`.
- Branch `main`, no commits and no remote, so there is no backup of this work yet.
