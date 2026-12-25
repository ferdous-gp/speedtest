# Logs and alarms

On AWS, both containers write to the CloudWatch log group `/speedtest/site`, kept for 14 days.
On your computer, use `bash scripts/local.sh logs`.

Each request is one JSON line: `timestamp`, `severity`, `service`, `environment`,
`request_id`, `client_address`, `method`, `path`, `status`, `bytes`, `duration_ms`. The same
`request_id` appears in both containers. Query strings, cookies, other headers and contents
are never logged. nginx's and Apache's own error messages are plain text.

| Alarm | When | Does |
|---|---|---|
| `speedtest-unhealthy` | No good health check for 5 minutes | Email |
| `speedtest-server-errors` | 5 or more server errors a minute, in 3 of 5 minutes | Email |
| `speedtest-rate-limited` | 100 or more refused requests a minute, for 5 minutes | Email |
| `speedtest-traffic-warning` | Over 50 GB in 24 hours | Email |
| `speedtest-traffic-hourly-stop` | Over 40 GB in an hour | **Stops the server**, email |
| `speedtest-traffic-daily-stop` | Over 100 GB in 24 hours | **Stops the server**, email |
| Budget `speedtest-monthly` | 40 USD, 50 USD | Email; at 50 USD **stops the server** |

"Unhealthy" also fires after a stop and while a server is replaced. That is expected.

The health check runs inside the server. A broken address or firewall looks healthy to it, so
outside access is only checked at each deployment.
