# Architecture

```mermaid
flowchart LR
  V[Visitor] -->|80, 443| N
  subgraph S[One EC2 server with an Elastic IP]
    N[nginx] -->|8080, private network| L[LibreSpeed on PHP and Apache]
  end
  R[ECR images] --> S
  P[Release record] --> S
  S --> C[CloudWatch logs and alarms] --> E[Email]
  C -->|traffic limits| X[Stop the server]
  B[Monthly budget] --> E
  B --> X
```

In words: visitors reach nginx on ports 80 and 443. nginx sends the page itself and passes
test requests to LibreSpeed on a private network. The server gets its images from ECR and
reads which ones to run from a release record. Logs go to CloudWatch. Alarms and the budget
send email, and can stop the server.

## The two containers

| | nginx | LibreSpeed |
|---|---|---|
| Does | HTTPS, the page, limits, access log | Ping, download, upload, "your address" |
| Reachable from | The internet | nginx only |
| Runs as | root to read the key, then `nginx` for requests | `www-data` |

Both have a read-only disk and almost no Linux privileges. They restart by themselves after
a crash. LibreSpeed's result storage, stability page and address lookup are not in the images.

## Limits for each visitor

| What | Limit |
|---|---|
| Download speed | 50 Mbit/s for each connection. A browser test uses 4: about 200 Mbit/s. A special program can use 5: 250 Mbit/s |
| Downloads | 5 at once; 20 a minute, 12 of them at once in a burst; always 100 MB each |
| Pings, uploads, address | 8 at once; 10 a second, burst of 40; at most 25 MB each |
| Pages and files | 20 a second, burst of 100 |

Above a limit the visitor gets HTTP 429 and the page says so. Everybody behind one shared
address, such as an office, shares these limits. A visitor who uploads faster than about
1.6 Gbit/s for a whole test is refused, because each upload block is one request.

## Our own page scripts

LibreSpeed treats a refused request as good data and would show invented speeds. Two small
scripts in `docker/nginx/page/` fix that without changing LibreSpeed's files:
`worker-guard.js` turns failed and silent requests into errors, and `status.js` shows a
message and hides the numbers.

## The code and its checks

`scripts/check.sh` runs on your computer, and a deployment accepts only its result. AWS CodeBuild can
run the same command on the code in CodeCommit. It has no access to the site. See
[decision 7](../decisions/0007-checks-on-aws-and-vulnerability-scan.md).

## Settings that must stay together

- The release record, `REQUEST_RATE` and all versions have one source each: Terraform, the
  Compose file and `versions.env`. `scripts/local.sh` alone raises the request rate, because
  a browser on the same computer uploads at over 10 Gbit/s.
- `settings.json` and `status.js` hold the same LibreSpeed settings; a unit test compares them.
- Terraform ignores changes to the startup data, which is used only by a new server. Later
  changes to the container settings and server scripts come with each release, inside the
  nginx image. See [decision 3](../decisions/0003-updates-in-place-with-a-release-record.md).
