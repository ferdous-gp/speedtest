# Current Status

Updated: 2026-12-29, after the first deployment and three updates. This is the current page. It
replaces `HANDOVER.md`.

## Current task
Finish the deployment on AWS: only the stop test is left before the address may be shared.
AI-DLC scope `infra`, now in Environment Provisioning. Its documents are not written yet, nor are
those of Deployment Execution and Observability Setup.
Record: `aidlc/spaces/default/intents/261224-librespeed-aws/`.

## Last completed action
- The site is live in us-east-1 with release `101adc1`. `terraform output` in `infra/site`, or the newest
  report in `reports/`, gives its address.
- The first update, `27f1789`, fixed tests that failed on slow, distant connections, and gave the site its own name,
  icon and colours. The second, `7e0c56d`, made the upload gauge light blue.
  The third, `101adc1`, removed LibreSpeed's slogans and the empty space above the button.
- All 10 checks on AWS passed for `7e0c56d`, and the owner confirmed the test alarm email. `deploy.sh`
  was cut off while it waited for that answer, after the update was done.

## Commands and tests run
The results are in `docs/testing/results.md`, and the newest run is in `reports/check-report.md`.

## Branch and git status
Branch `main`, no remote set. A cleaned copy without `aidlc/` is public on GitHub and is the
local branch `public`. Push only from that branch, never `main`. The Terraform state is only in
`state/` on this computer and is not in git. The push hook is not turned on.
Not committed: the workflow notes in `aidlc/`.

## Decisions needed from you
1. Approve the stop test in `docs/operations/deployment.md` before you share the address.
2. Decide whether the upload result on slow connections should be made more exact, and whether a
   Region closer to you is worth a new server.
3. Later: stop using the root user, and delete its permanent access key if nothing uses it. Approve
   the CodeCommit repository and CodeBuild project if you still want them.

## Known limits
- `scripts/ci.sh` and `infra/ci` have never run on AWS. Going back with `--back-to` has not either.
- The log test used LocalStack and dummy credentials, not real CloudWatch.
- Safari has not been checked. The checklist is `docs/testing/safari-checklist.md`.
- Everything marked `[assumption]` in the docs needs AWS to confirm it.
- The fixes for R-06 to R-10 were tested, but not reviewed by a second reviewer.

## Next recommended task
The stop test. It needs a valid `aws login`. Also open: the button moves down when the visitor's
address appears during a test (`docker/nginx/page/status.css`).
