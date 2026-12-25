# 4. An hourly traffic stop beside the daily one

Status: accepted with the build plan, 2026-12-25

## Context

AWS reports traffic late, so a daily limit of 100 GB can be passed by a lot in a sudden burst.
After a daily stop, that alarm also cannot act again for up to a day [assumption].

## Decision

Two alarms stop the server: 100 GB in the last 24 hours and 40 GB in the last hour. Both are
checked every minute over a moving window. A monthly budget of 50 USD is the third stop.

## Consequences

- About 130 full browser tests at 200 Mbit/s in one hour stop the site. So does one special
  program at 250 Mbit/s in about 20 minutes.
- Up to about 15 minutes of traffic can still follow a limit [assumption]. See R3 in
  `docs/security/accepted-risks.md`.
- Security: somebody can use the stop to take the site offline. See R6.
- The stops are not proven until they are tested on AWS.

## Alternatives rejected

- Email only: nothing limits the cost while you are away.
- Only a daily stop: too slow for a burst, and not ready again after a restart.
