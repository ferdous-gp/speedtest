# Test results

## Latest run: 13 checks, after the CI Pipeline changes

`bash scripts/check.sh` in the project folder, 2026-12-25 10:38 UTC, 9 min 8 s: all 13 checks passed.
New or changed since the runs below:

| Test | Ran on | Result |
|---|---|---|
| Vulnerability scan of both images (check 6) | Docker, Grype v0.124.0 | No High or Critical with a fix. Without one: 11 Critical and 84 High, see risk R10 |
| Shell script unit tests | Docker, stand-ins | 69 passed (55 before) |
| Terraform tests | Docker, mocked AWS | 19 passed (14 before); 5 are for `infra/ci` |
| Scan decision unit tests | Docker | 5 passed |

The same 13 checks passed at 10:27 UTC in AWS's CodeBuild image, run in Docker on this computer
with 4 GB of memory and 2 processors, in about 16 minutes. That is a rehearsal. CodeBuild itself, CodeCommit
and `infra/ci` have never run on AWS.

## After the first deployment: slow connections and the new look

The first real tests against AWS, on 2026-12-25 over a connection with a ping of about 260 ms, found a
fault that the local tests had missed. `worker-guard.js` counted 8 seconds without progress as a dead
server, but on a slow or long connection uploaded data needs longer than that to leave the network
buffer, and the first ping waits behind it. From the first uploaded byte the limit is now 20 seconds.

| Test | Result |
|---|---|
| Real AWS, release `2bb0373`, Chromium in a container | 2 of 3 full tests failed, 1 gave results |
| Real AWS, release `2bb0373`, Chrome on the Mac | 2 full tests gave results |
| Real AWS, release `27f1789` with the fix, Chromium in a container | 3 of 3 full tests gave results |
| Real AWS, release `27f1789`, Chrome on the Mac | 1 full test gave results |
| Real AWS, release `27f1789`, `scripts/smoke-aws.sh` | 10 checks passed. The alarm email was not confirmed yet |
| Real AWS, release `7e0c56d`, `scripts/smoke-aws.sh` | 10 checks passed. The script was cut off while it waited for the answer about the email |
| Real AWS, test alarm `speedtest-rate-limited`, sent 2026-12-25 12:25 UTC | Passed: the owner confirmed on 2026-12-26 that the email arrived |
| Real AWS, release `7e0c56d`, Chrome on the Mac | 1 full test gave results: 101 Mbit/s down, 26.1 up, ping 261 ms. Both gauge colours right |
| All 13 local checks, release `101adc1`, 2026-12-28 20:01 UTC | Passed. A browser showed 204 Mbit/s down at the speed limit |
| Real AWS, release `101adc1`, `scripts/smoke-aws.sh` | All checks passed, and the owner confirmed the test alarm email |
| Real AWS, release `101adc1`, Chrome on the Mac | 1 full test gave results: 78.5 Mbit/s down, 44.8 up, ping 233 ms. The slogans are gone. The button moves down about 130 pixels when the visitor's address appears |
| Local, 5 Mbit/s up and 250 ms away, old page | Chromium failed 3 of 3, Firefox passed 3 of 3 |
| Local, same connection, fixed page | Chromium and Firefox passed 3 of 3 |
| Local, readability of all text in the new colours | Lowest contrast 4.58 (at least 4.5 required), on computer and phone size |

Known limit, not changed: on slow connections Chromium shows too high an upload speed, about 10 Mbit/s on
a simulated 5 Mbit/s line. LibreSpeed counts data as sent when it leaves the browser, and its settings do
not skip the first burst (`time_ulGraceTime` is 0).

## Fixes before the first deployment

Run on their own on 2026-12-25, before the full run on the first commit:

| Test | Result |
|---|---|
| Update and deploy scripts, with stand-ins | 49 passed, 11 of them new |
| `tests/integration/server.sh` | 41 checks passed (34 before). An update is killed half-way, and the next one goes back to the good release |
| `tests/integration/browser.sh` | 14 browser tests and 7 checks passed. With a silent backend the error comes after 16.9 s in Chromium and 17.0 s in Firefox |

## Runs before the CI Pipeline changes

2026-12-25, on an ARM Mac with Docker 29.8.2 (OrbStack). These runs tested the same code, with 12 checks.

| Command | Where | Finished (UTC) | Time | Result |
|---|---|---|---|---|
| `bash .work/clean-copy/scripts/check.sh` | A clean copy, without `.git`, `.work`, `reports` and `state` | 08:54 | 8 min 33 s | All 12 checks passed |
| `bash scripts/check.sh` | The project folder | 09:02 | 8 min 23 s | All 12 checks passed |
| `bash scripts/check.sh` | The project folder, again | 09:12 | 8 min 20 s | All 12 checks passed |

The third run was needed because a run started by mistake at 09:03 and cut off during check 1
had overwritten the report. No check failed in it.

Nothing was committed yet, so `scripts/deploy.sh` will not accept these results. Run
`bash scripts/check.sh` again after the first commit. The report of the last run is
`reports/check-report.md`. The clean copy was deleted afterwards.

## What passed

The counts were the same in all three runs. Where a measurement differed, the figures are given in
the order of the runs above.

| Test | Ran on | Result |
|---|---|---|
| Pins, vendored files, secret scan, format, lint | This computer and Docker | Passed |
| Page script unit tests | Docker | 31 passed; 98.69% of lines covered (at least 80% required) |
| Shell script unit tests | Docker, stand-ins for `aws`, `docker` and `curl` | 55 passed |
| Terraform tests | Docker, mocked AWS | 14 passed |
| Start, pages, endpoints, recovery after a crash, server files not downloadable | Docker | 37 checks passed |
| Limits for each visitor | Docker | 19 checks passed |
| Speed cap | Docker | 3 checks passed; 174.1, 167.2 and 169.4 Mbit/s for one visitor (100 to 210 allowed) |
| Chromium and Firefox | Docker | 14 browser tests and 7 checks passed |
| Four visitors at once, log format and rotation | Docker | 15 checks passed |
| Package install, first start, update, return, failed update, renewal | Amazon Linux container, stand-ins for AWS | 34 checks passed |
| CloudWatch log settings | Docker 25.0.18 in an Amazon Linux container, LocalStack | 13 checks passed |
| `infra/site` applied, compared and destroyed | LocalStack emulator | 25 resources, 15 checks passed |

- One visitor's full test sent 81, 87 and 84 requests. None was refused.
- The page loaded in 0.2 to 0.3 seconds at a simulated 50 Mbit/s (under 2 seconds required).
- A crashed container was healthy again within 1 second.

These speeds prove that the limit works. They say nothing about the internet speed on AWS.

The four commands in the stage's `unit-test-instructions.md` were also run on their own on the
same code: 31, 55 and 14 tests passed, and coverage was 98.69%.

## A changed setting reaches the running container

`tests/integration/server.sh` reads the memory limit of the running nginx container:

| Step | Limit |
|---|---|
| First release | 256 MB |
| Update to a second release that sets another limit | 200 MB |
| A release with 128 MB that never becomes healthy | 128 MB, then 200 MB again by itself |
| Going back to the first release | 256 MB |

## What the CloudWatch log test shows

- **It shows:** the server's Docker version accepts the settings in `compose.aws.yaml`, the
  containers run with exactly those settings, and lines from both containers arrive in LocalStack.
  Without a log group the site still starts, and Docker's own log names the cause.
- **It does not show:** that real CloudWatch accepts the logs, that the server's role allows it, or
  that Docker gets its sign-in from the server. The test uses dummy credentials.

## An earlier failed run

An earlier run in a clean copy failed one deploy test. The cause was in the test, not in
`deploy.sh`: the stand-in for `docker login` did not read the password it was sent, so the test
failed when the timing was unlucky. The stand-in now reads and checks the password. The runs
above were made after that fix.

## Not tested

| What | Why |
|---|---|
| Registry, budget and its stop, resource tags on the emulator | LocalStack 4.14.0 does not offer the first two and fails on tagged alarms |
| Safari | No automated test. Use the [checklist](safari-checklist.md) |
| Real server start, 5 minute recovery, 100 Mbit/s, automatic stops, opening a Session Manager session by hand | Not tested on AWS yet. See [measurements](../operations/speed-measurement.md) |

## Safari results

None yet.

## Stop test on AWS

Not run yet, so nothing proves on AWS that the server stops by itself. The steps are in the [deploy guide](../operations/deployment.md).

## Measurements on AWS

None yet.
