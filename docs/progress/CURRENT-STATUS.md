# Current Status

Updated: 2026-12-25, after the first deployment and one update. This is the current page. It
replaces `HANDOVER.md`.

## Current task
Finish the deployment on AWS: confirm the alarm email and do the stop test.
AI-DLC scope `infra`, now in Environment Provisioning. Its documents are not written yet, nor are
those of Deployment Execution and Observability Setup.
Record: `aidlc/spaces/default/intents/261224-librespeed-aws/`.

## Last completed action
- The site is live in us-east-1 with release `27f1789`. `terraform output` in `infra/site`, or the newest
  report in `reports/`, gives its address.
- That release fixes tests that failed on slow, distant connections, and gives the site its own name,
  icon and colours.
- `deploy.sh` is not finished for it: the last check waits for the alarm email.

## Commands and tests run
The results are in `docs/testing/results.md`, and the newest run is in `reports/check-report.md`.

## Branch and git status
Branch `main`, three commits, no remote, so there is no backup of this work. The Terraform state is only in
`state/` on this computer and is not in git. The push hook is not turned on.
The upload gauge in light blue is committed and is the next release for AWS.

## Decisions needed from you
1. Confirm the AWS email subscription, then say when the test alarm arrives.
3. Approve the stop test in `docs/operations/deployment.md` before you share the address.
4. Decide whether the upload result on slow connections should be made more exact, and whether a
   Region closer to you is worth a new server.
5. Later: stop using the root user, and delete its permanent access key if nothing uses it. Approve
   the CodeCommit repository and CodeBuild project if you still want them.

## Known limits
- `scripts/ci.sh` and `infra/ci` have never run on AWS. Going back with `--back-to` has not either.
- The log test used LocalStack and dummy credentials, not real CloudWatch.
- Safari has not been checked. The checklist is `docs/testing/safari-checklist.md`.
- Everything marked `[assumption]` in the docs needs AWS to confirm it.
- The fixes for R-06 to R-10 were tested, but not reviewed by a second reviewer.

## Next recommended task
The email confirmation, then the stop test.
