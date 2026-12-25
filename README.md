# Speed test site

A public internet speed test: [LibreSpeed](https://github.com/librespeed/speedtest) v6.3.3
behind nginx, for one small AWS server with a fixed address. No results are stored.

**Not deployed yet.** So far it has run only in Docker and on the LocalStack emulator.

## Try it on your computer

You need Docker and bash.

```bash
bash scripts/local.sh start     # build, start, wait until healthy
bash scripts/local.sh status
bash scripts/local.sh logs
bash scripts/local.sh stop      # keeps the certificate
bash scripts/local.sh reset     # removes this project's containers and certificate
```

Open <https://127.0.0.1:8453/>. Your browser warns about the certificate because it is
self-signed. To use other ports, copy `.env.example` to `.env` and change them.

## Run the checks

```bash
bash scripts/check.sh
```

This runs every test in order and stops at the first failure. It takes about 10 minutes,
needs no AWS account and changes nothing in AWS. It needs the internet, also for the current list
of known vulnerabilities. The result is in `reports/check-report.md`.

To let git refuse a push to `main` that has not passed the checks:

```bash
git config core.hooksPath scripts/git-hooks
```

The same checks can run on AWS: see [checks on AWS](docs/operations/checks-on-aws.md).

Unit tests alone:

```bash
bash tests/run-unit.sh tests/unit/worker-guard.test.mjs tests/unit/status.test.mjs
```

## Deploy

Read [docs/operations/deployment.md](docs/operations/deployment.md) first. Deploying costs
money, and each change waits for your typed approval.

## What is where

| Folder or file | Contents |
|---|---|
| `vendor/librespeed/` | LibreSpeed, unmodified, with a checksum list |
| `docker/` | The two images, and the Compose file the server uses |
| `infra/` | Terraform: `registry` for the images, `site` for the server, `ci` for the code repository and checks |
| `scripts/` | Local, check, deploy and start commands; `scripts/server/` runs on the server; `scripts/git-hooks/` has the push hook |
| `tests/` | Unit, container, browser and emulator tests |
| `buildspec.yml` | What AWS CodeBuild runs |
| `versions.env` | Every pinned version |
| `docs/` | See below |

## Documentation

- [Architecture](docs/architecture/overview.md) and [decisions](docs/decisions/)
- Operations: [deployment](docs/operations/deployment.md), [rollback](docs/operations/rollback.md),
  [certificate renewal](docs/operations/certificate-renewal.md),
  [restart after a stop](docs/operations/restart-after-stop.md),
  [speed measurement](docs/operations/speed-measurement.md),
  [checks on AWS](docs/operations/checks-on-aws.md), [logs and alarms](docs/operations/logs-and-alarms.md)
- Tests: [results](docs/testing/results.md), [Safari checklist](docs/testing/safari-checklist.md)
- [Risks to accept](docs/security/accepted-risks.md)
- [Current status](docs/progress/CURRENT-STATUS.md)
