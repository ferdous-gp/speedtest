# Current Status

Updated: 2026-12-25, before the first deployment. This is the current page. It replaces `HANDOVER.md`.

## Current task
Deploy the LibreSpeed speed test site to AWS (one server with an Elastic IP, us-east-1).
AI-DLC scope `infra`, 8 of 12 stages done. Record: `aidlc/spaces/default/intents/261224-librespeed-aws/`.

## Last completed action
- The checks now have 13 steps, with a vulnerability scan, and can also run on AWS CodeBuild. A git
  hook can guard pushes to `main`. See decision 7 in `docs/decisions/`.
- The review findings R-06 to R-10 and T-01 are fixed: what `deploy.sh` says after a failed update,
  updates that are cut off, and the silent-backend browser test.
- You approved all 10 risks, the first commit on this computer, and the use of the root sign-in for
  the first deployment. The server image is set in `versions.env`.

## Commands and tests run
The results are in `docs/testing/results.md`, and the newest run is in `reports/check-report.md`.

## Branch and git status
Branch `main`, first commit made on 2026-12-25. No remote, so there is no backup of this work.
The push hook is not turned on.

## Decisions needed from you
1. Approve each plan that `scripts/deploy.sh` shows.
2. After the deployment: confirm the AWS email subscription, and do the stop test in
   `docs/operations/deployment.md` before you share the address.
3. Later: stop using the root user for this account, and delete its permanent access key if nothing
   uses it. Approve creating the CodeCommit repository and CodeBuild project if you still want them.

## Known limits
- `scripts/deploy.sh`, `scripts/ci.sh`, `infra/registry` and `infra/ci` have never run on AWS.
- The log test used LocalStack and dummy credentials, not real CloudWatch.
- Safari has not been checked. The checklist is `docs/testing/safari-checklist.md`.
- Everything marked `[assumption]` in the docs needs AWS to confirm it.
- The fixes for R-06 to R-10 were tested, but not reviewed by a second reviewer.

## Next recommended task
Run `bash scripts/check.sh`, then `bash scripts/deploy.sh`.
