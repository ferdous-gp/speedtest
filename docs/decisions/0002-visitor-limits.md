# 2. Separate limits for downloads and other requests

Status: accepted with the build plan, 2026-12-25

## Context

One limit for everything cannot work. A download test needs 4 requests, while a fast upload
needs several a second. nginx can limit speed for a connection, not for a visitor, and it
ignores the limit when buffering is fully off.

## Decision

- 50 Mbit/s for each connection and 5 downloads at once, with 4 used by a test.
- 20 downloads a minute with a burst of 12; pings and uploads 10 a second with a burst of 40.
- Small buffers in memory, none on disk. Downloads are always 100 MB.

The tests measured 174 Mbit/s for a full download test and no refused request in a normal test.

## Consequences

- Results in the browser stop at about 200 Mbit/s, because a test uses 4 connections. The page
  says so.
- A special program can use all 5 connections and hold 250 Mbit/s, about 110 GB an hour. One
  address can then reach the hourly stop of 40 GB in about 20 minutes. The limit of 20
  downloads a minute does not prevent this. See R6 in `docs/security/accepted-risks.md`.
- Uploads faster than about 1.6 Gbit/s for a whole test are refused.
- Visitors behind one address share the limits.
- Security: the limits slow down abuse. The automatic stops are the real cost control.

## Alternatives rejected

- 2 requests a second for everything: refuses fast uploads, yet allows endless downloads.
- A web firewall or CDN: more cost, and a CDN would falsify the measurement.
