#!/usr/bin/env bash
# Checks the deployed site from this computer: pages, certificate, open ports, rate
# limit, logs and alarm email. deploy.sh runs it; it can also be run alone.
#
#   bash scripts/smoke-aws.sh
#
# It sends one test alarm. It changes nothing else.
set -euo pipefail

# shellcheck source=scripts/lib/common.sh
. "$(dirname "$0")/lib/common.sh"
# shellcheck source=scripts/lib/tools.sh
. "${PROJECT_ROOT}/scripts/lib/tools.sh"
# shellcheck source=scripts/lib/aws.sh
. "${PROJECT_ROOT}/scripts/lib/aws.sh"
load_versions
use_public_docker_config
connect_to_aws

address="$(site_output public_address)" || fail "Could not read the site's address."
log_group="$(site_output log_group)" || fail "Could not read the log group's name."
readonly SITE="https://${address}"

ok() {
  printf 'PASS  %s\n' "$1"
}

# expect_status <status> <path>
expect_status() {
  local got
  got="$(curl --insecure --silent --output /dev/null --write-out '%{http_code}' --max-time 20 "${SITE}$2")" || true
  [ "${got}" = "$1" ] || fail "${SITE}$2 answered ${got}, expected $1"
  ok "$2 answers $1"
}

page="$(curl --insecure --silent --fail --max-time 20 "${SITE}/")" || fail "The page does not load."
grep -q 'id="start-button"' <<<"${page}" || fail "The page has no Start button."
ok "the page loads"
redirect="$(curl --silent --output /dev/null --write-out '%{http_code} %{redirect_url}' --max-time 20 "http://${address}/")" || true
[ "${redirect}" = "301 ${SITE}/" ] || fail "HTTP does not redirect to HTTPS: ${redirect}"
ok "HTTP redirects to HTTPS"
expect_status 200 /backend/empty.php
expect_status 200 /backend/getIP.php
expect_status 404 /results/telemetry.php
expect_status 404 /healthz

certificate="$(openssl s_client -connect "${address}:443" </dev/null 2>/dev/null | openssl x509 -noout -text)" ||
  fail "Could not read the certificate."
grep -q "IP Address:${address}" <<<"${certificate}" || fail "The certificate is not for ${address}."
ok "the certificate is for ${address}; it expires on $(sed -n 's/.*Not After : //p' <<<"${certificate}")"

for port in 21 22 25 2375 2376 3000 3306 3389 5432 6379 8000 8080 8081 8443 9000; do
  # The connection time stays zero when nothing accepts the connection.
  connected="$(curl --silent --output /dev/null --write-out '%{time_connect}' \
    --connect-timeout 2 --max-time 3 "telnet://${address}:${port}" </dev/null)" || true
  case "${connected}" in
    0.000000) ;;
    [0-9]*) fail "Port ${port} is open." ;;
    *) fail "Could not test port ${port}." ;;
  esac
done
ok "15 other common ports are closed"

limited=no
for _ in $(seq 1 30); do
  status="$(curl --insecure --silent --head --output /dev/null --write-out '%{http_code}' --max-time 10 "${SITE}/backend/garbage.php")" || true
  [ "${status}" != 429 ] || limited=yes
done
[ "${limited}" = yes ] || fail "30 quick requests were not limited."
ok "a burst is refused with 429"

marker="smoke-$(date +%s)"
curl --insecure --silent --output /dev/null --max-time 20 "${SITE}/${marker}" || fail "Could not send the test event."
found=0
for _ in $(seq 1 30); do
  sleep "${POLL_SECONDS:-10}"
  found="$(aws_cli logs filter-log-events --log-group-name "${log_group}" \
    --filter-pattern "\"${marker}\"" --query 'length(events)' --output text)" ||
    fail "Could not read the logs."
  [ "${found}" = 0 ] || break
done
[ "${found}" != 0 ] || fail "The test event did not reach CloudWatch within 5 minutes."
ok "the test event reached CloudWatch"

# This alarm only sends an email. The alarms that stop the server are not touched.
aws_cli cloudwatch set-alarm-state --alarm-name speedtest-rate-limited \
  --state-value ALARM --state-reason "Test from scripts/smoke-aws.sh" || fail "Could not send the test alarm."
printf '\nA test alarm was sent. If you never confirmed the subscription email from AWS, do that first.\n'
printf 'Type "received" when the alarm email has arrived, or anything else if it has not: '
read -r answer || answer=""
[ "${answer}" = received ] || fail "The alarm email was not received."
ok "the alarm email arrived"

log "All checks on AWS passed"
