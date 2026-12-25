# shellcheck shell=bash
# Shared helpers for the container tests. Sourced, never run.
#
# The tests use their own Compose project and ports, so a site started with
# scripts/local.sh is left alone.

# shellcheck source=scripts/lib/common.sh
. "$(dirname "${BASH_SOURCE[0]}")/../../scripts/lib/common.sh"
# shellcheck source=scripts/lib/tools.sh
. "${PROJECT_ROOT}/scripts/lib/tools.sh"

TEST_PROJECT=speedtest-check
CHECKS_PASSED=0

load_versions
export HTTP_PORT="${CHECK_HTTP_PORT:-18090}"
export HTTPS_PORT="${CHECK_HTTPS_PORT:-18453}"
export PUBLIC_ADDRESS=127.0.0.1
use_local_settings
use_public_docker_config

pass() {
  CHECKS_PASSED=$((CHECKS_PASSED + 1))
  printf 'PASS  %s\n' "$1"
}

# expect <what is checked> <expected> <actual>
expect() {
  [ "$2" = "$3" ] || fail "$1: expected '$2', got '$3'"
  pass "$1"
}

# expect_match <what is checked> <extended regular expression> <actual>
expect_match() {
  printf '%s' "$3" | grep -Eq "$2" || fail "$1: '$3' does not match '$2'"
  pass "$1"
}

# expect_between <what is checked> <minimum> <maximum> <actual number>
expect_between() {
  awk -v low="$2" -v high="$3" -v value="$4" \
    'BEGIN { exit !(value ~ /^[0-9.]+$/ && value + 0 >= low && value + 0 <= high) }' ||
    fail "$1: expected $2 to $3, got '$4'"
  pass "$1 (measured $4, allowed $2 to $3)"
}

finished() {
  printf '%s: %s checks passed\n' "$1" "${CHECKS_PASSED}"
}

site() {
  compose "${TEST_PROJECT}" "$@"
}

start_site() {
  local output
  output="$(site up --build --detach --wait --wait-timeout 120 librespeed nginx 2>&1)" || {
    tail -n 20 <<<"${output}" >&2
    site logs --tail 50 >&2
    fail "The test site did not become healthy."
  }
}

# Removes only this test project's containers, networks and certificate.
stop_site() {
  site --profile emulator down --volumes --remove-orphans >/dev/null 2>&1 || true
}

# The AWS emulator, on a Docker network with no way out. Everything that talks to it
# gets dummy credentials and its address, so nothing can reach a real account.
EMULATOR_NETWORK="${TEST_PROJECT}_emulator"
EMULATOR_ENVIRONMENT=(
  --env AWS_ACCESS_KEY_ID=test
  --env AWS_SECRET_ACCESS_KEY=test
  --env AWS_REGION=us-east-1
  --env AWS_ENDPOINT_URL=http://localstack:4566
  # Fail soon instead of repeating a request that LocalStack cannot answer.
  --env AWS_MAX_ATTEMPTS=3
)

start_emulator() {
  site --profile emulator up --detach --wait --wait-timeout 180 localstack >/dev/null 2>&1 || {
    site --profile emulator logs localstack >&2
    fail "LocalStack did not start."
  }
}

emulator_aws() {
  docker run --rm --network "${EMULATOR_NETWORK}" "${EMULATOR_ENVIRONMENT[@]}" \
    --env AWS_EC2_METADATA_DISABLED=true --env AWS_PAGER= \
    "${AWS_CLI_IMAGE}" "$@"
}

container_id() {
  site ps --all --quiet "$1"
}

# Clears nginx's per-visitor counters. Docker gives a finished container's address
# to the next one, so without this a new visitor could inherit an old limit.
forget_visitors() {
  site restart --no-deps nginx >/dev/null 2>&1
  wait_until_healthy nginx 30 || fail "nginx did not become healthy after a restart"
}

# client <curl arguments...>: a visitor inside the Docker network. Containers that
# run at the same time have different addresses, like separate visitors.
client() {
  docker run --rm --network "${TEST_PROJECT}_app" --entrypoint curl \
    "${LIBRESPEED_IMAGE}" --insecure --silent --show-error --max-time 60 "$@"
}

# client_shell <script>: as above, for several requests from one address.
client_shell() {
  docker run --rm --network "${TEST_PROJECT}_app" --entrypoint bash \
    "${LIBRESPEED_IMAGE}" -c "$1"
}

wait_until_healthy() {
  local service="$1" limit="$2" started=${SECONDS} state
  while [ $((SECONDS - started)) -lt "${limit}" ]; do
    state="$(docker inspect --format '{{.State.Health.Status}}' "$(container_id "${service}")")"
    [ "${state}" = healthy ] && return 0
    sleep 1
  done
  return 1
}
