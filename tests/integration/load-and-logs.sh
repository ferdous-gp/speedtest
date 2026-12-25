#!/usr/bin/env bash
# Several visitors at once, then the logs: format, request IDs, privacy, rotation.
set -euo pipefail
# shellcheck source=tests/integration/lib.sh
. "$(dirname "$0")/lib.sh"

readonly VISITORS=4

trap stop_site EXIT
stop_site
start_site

results="${WORK_DIR}/load"
rm -rf "${results}"
mkdir -p "${results}"

# full_test <result file>
full_test() {
  docker run --rm --network "${TEST_PROJECT}_app" --entrypoint bash \
    --volume "${PROJECT_ROOT}/tests/integration:/visitor:ro" \
    "${LIBRESPEED_IMAGE}" /visitor/visitor.sh https://nginx >"$1"
}

refusals() {
  grep -c '^429$' "$1" || true
}

full_test "${results}/alone"
expect "one visitor's full test: requests refused with 429" 0 "$(refusals "${results}/alone")"
expect "one visitor's full test: failed requests" 0 "$(grep -vc '^200$' "${results}/alone" || true)"
log "requests in that test: $(wc -l <"${results}/alone" | tr -d ' ')"

for visitor in $(seq "${VISITORS}"); do
  full_test "${results}/visitor-${visitor}" &
done
while [ -n "$(jobs -r)" ]; do
  for service in nginx librespeed; do
    docker inspect --format "${service} {{.State.Health.Status}}" "$(container_id "${service}")" >>"${results}/health"
  done
  sleep 2
done
wait
expect "${VISITORS} visitors at once: checks that found a container not healthy" 0 \
  "$(grep -vc ' healthy$' "${results}/health" || true)"
for visitor in $(seq "${VISITORS}"); do
  expect_between "visitor ${visitor} of ${VISITORS}: successful requests" 15 100000 \
    "$(grep -c '^200$' "${results}/visitor-${visitor}" || true)"
done
for service in nginx librespeed; do
  expect "${service} did not restart or run out of memory" "0 false" \
    "$(docker inspect --format '{{.RestartCount}} {{.State.OOMKilled}}' "$(container_id "${service}")")"
done

# A request with things that must never be logged.
client --output /dev/null --cookie 'session=test-cookie-value' --user-agent test-agent-value \
  --data 'secret=test-body-value' 'https://nginx/backend/empty.php?token=test-query-value'
client --output /dev/null 'https://nginx/missing"page?token=test-query-value'
site stop librespeed >/dev/null 2>&1
expect_match "a stopped LibreSpeed gives an error, not data" '^50[24]$' \
  "$(client --output /dev/null --write-out '%{http_code}' 'https://nginx/backend/empty.php?token=test-query-value')"
site start librespeed >/dev/null 2>&1

summary="$({
  docker logs "$(container_id nginx)" 2>&1
  docker logs "$(container_id librespeed)" 2>&1
} | docker run --rm --interactive --network none --volume "${PROJECT_ROOT}/tests/integration:/checks:ro" \
  "${NODE_IMAGE}" node /checks/check-logs.mjs)" || fail "log format: ${summary}"
pass "log format and privacy (${summary})"

# --- rotation: write far more than three files of 10 MB
for service in nginx librespeed; do
  expect "${service} log rotation settings" "json-file 10m 3" \
    "$(docker inspect --format '{{.HostConfig.LogConfig.Type}} {{index .HostConfig.LogConfig.Config "max-size"}} {{index .HostConfig.LogConfig.Config "max-file"}}' "$(container_id "${service}")")"
done
client_shell 'for n in 1 2 3 4 5 6 7 8; do curl -ksS -o /dev/null "https://nginx/burst?n=[1-22000]" & done; wait'
written="$(docker logs "$(container_id nginx)" 2>/dev/null | wc -c | awk '{ printf "%.1f", $1 / 1000000 }')"
expect_between "nginx log kept after a burst of 176,000 requests, in MB" 5 33 "${written}"
expect "the oldest lines were dropped" "" \
  "$(docker logs "$(container_id nginx)" 2>/dev/null | grep getIP.php | head -n 1 || true)"

finished "Load and logs"
