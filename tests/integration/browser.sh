#!/usr/bin/env bash
# Runs the browser tests in Chromium and Firefox against the containers, putting
# the servers in the state each group of tests needs.
set -euo pipefail
# shellcheck source=tests/integration/lib.sh
. "$(dirname "$0")/lib.sh"

readonly BROWSER_IMAGE=speedtest-browser-tests:local
readonly BROWSER="${TEST_PROJECT}-browser"

cleanup() {
  docker rm --force "${BROWSER}" >/dev/null 2>&1 || true
  stop_site
}
trap cleanup EXIT
cleanup

docker build --quiet --build-arg PLAYWRIGHT_IMAGE="${PLAYWRIGHT_IMAGE}" \
  --tag "${BROWSER_IMAGE}" "${PROJECT_ROOT}/tests/browser" >/dev/null ||
  fail "Could not build the browser test image."
build_shell_test_image || fail "Could not build the image with the tc command."

mkdir -p "${PROJECT_ROOT}/reports/browser"
start_site
docker run --detach --name "${BROWSER}" --network "${TEST_PROJECT}_app" \
  --shm-size 1g --env SITE_URL=https://nginx \
  --volume "${PROJECT_ROOT}/reports/browser:/reports" \
  --entrypoint sleep "${BROWSER_IMAGE}" infinity >/dev/null

# limit_sending <container> <tc arguments...>
limit_sending() {
  local container="$1"
  shift
  docker run --rm --network "container:${container}" --cap-add NET_ADMIN \
    --entrypoint tc "${SHELL_TEST_IMAGE}" qdisc replace dev eth0 root "$@"
}

browser_tests() {
  docker exec "${BROWSER}" npx playwright test --grep "$1" ||
    fail "Browser tests failed: $1"
  pass "browser tests $1"
}

nginx_429s() {
  docker logs "$(container_id nginx)" 2>/dev/null | grep -c '"status":429' || true
}

# A fast home connection. Without this the browser uploads at over 10 Gbit/s,
# which no real visitor can.
limit_sending "${BROWSER}" tbf rate 1gbit burst 1mb latency 50ms

browser_tests @normal
expect "requests refused with 429 during the full tests" 0 "$(nginx_429s)"

forget_visitors
browser_tests @theme

# A visitor far away with a slow upload. The browser gives data to the network much
# faster than it leaves, and then sees no progress for longer than 8 seconds.
forget_visitors
limit_sending "${BROWSER}" netem rate 5mbit delay 250ms limit 1000
browser_tests @slowupload
limit_sending "${BROWSER}" tbf rate 1gbit burst 1mb latency 50ms

forget_visitors
browser_tests @abort

forget_visitors
browser_tests @limited

forget_visitors
site stop librespeed >/dev/null 2>&1
browser_tests @unreachable

site start librespeed >/dev/null 2>&1
wait_until_healthy librespeed 30 || fail "LibreSpeed did not start again"
# nginx must have found LibreSpeed again, or it answers at once with an error.
for attempt in $(seq 1 30); do
  [ "$(client --output /dev/null --write-out '%{http_code}' https://nginx/backend/empty.php || true)" != 200 ] || break
  [ "${attempt}" -lt 30 ] || fail "nginx did not reach LibreSpeed again"
  sleep 1
done
site pause librespeed >/dev/null 2>&1
browser_tests @stalled
site unpause librespeed >/dev/null 2>&1

forget_visitors
limit_sending "$(container_id nginx)" netem rate 50mbit delay 10ms
browser_tests @pagespeed

finished "Browser tests"
