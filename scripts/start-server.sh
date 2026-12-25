#!/usr/bin/env bash
# Starts the server again after an automatic stop. Find the cause first.
# See docs/operations/restart-after-stop.md.
#
#   bash scripts/start-server.sh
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

instance="$(site_output instance_id)" || fail "Could not read the server's id."
address="$(site_output public_address)" || fail "Could not read the site's address."

state="$(aws_cli ec2 describe-instances --instance-ids "${instance}" \
  --query 'Reservations[0].Instances[0].State.Name' --output text)" || fail "Could not read the server's state."
[ "${state}" = stopped ] || fail "The server is ${state}, not stopped. Nothing to start."

alarm_state() {
  aws_cli cloudwatch describe-alarms --alarm-names "speedtest-traffic-$1" \
    --query 'MetricAlarms[0].StateValue' --output text
}

# GNU date and macOS date spell "yesterday" differently.
now="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
yesterday="$(date -u -d '24 hours ago' +%Y-%m-%dT%H:%M:%SZ 2>/dev/null || date -u -v-24H +%Y-%m-%dT%H:%M:%SZ)"
bytes="$(aws_cli cloudwatch get-metric-statistics --namespace AWS/EC2 --metric-name NetworkOut \
  --dimensions "Name=InstanceId,Value=${instance}" --start-time "${yesterday}" --end-time "${now}" \
  --period 3600 --statistics Sum --query 'sum(Datapoints[].Sum)' --output text)" ||
  fail "Could not read the traffic."
log "Traffic sent in the last 24 hours: $(awk -v b="${bytes}" 'BEGIN { printf "%.1f GB", b / 1e9 }')"

for attempt in $(seq 1 "${ALARM_ATTEMPTS:-90}"); do
  hourly="$(alarm_state hourly-stop)" || fail "Could not read the hourly traffic alarm."
  [ "${hourly}" != OK ] || break
  log "The hourly traffic alarm is ${hourly}. Waiting until it is OK, or it could not stop the server again."
  [ "${attempt}" -eq "${ALARM_ATTEMPTS:-90}" ] || sleep "${POLL_SECONDS:-60}"
done
[ "${hourly}" = OK ] || fail "The hourly traffic alarm is still ${hourly}. The server was not started."
daily="$(alarm_state daily-stop)" || fail "Could not read the daily traffic alarm."
[ "${daily}" = OK ] ||
  log "WARNING: the daily alarm is still ${daily}. Until the last 24 hours fall below 100 GB, only the hourly alarm can stop the server."

approve "This starts the server. Visitors can use it, and cost money, straight away." "start"
aws_cli ec2 start-instances --instance-ids "${instance}" >/dev/null || fail "Could not start the server."
POLL_SECONDS="${POLL_SECONDS:-5}" wait_for_site "${address}" "${SITE_ATTEMPTS:-60}" ||
  fail "The server was started, but https://${address}/ does not answer."
