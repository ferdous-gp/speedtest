#!/usr/bin/env bash
# The site on this computer, in Docker. Nothing here contacts AWS.
#
#   bash scripts/local.sh start    build and start, then wait until healthy
#   bash scripts/local.sh stop     stop, keeping the certificate
#   bash scripts/local.sh reset    stop and delete this project's containers and certificate
#   bash scripts/local.sh status   show the containers
#   bash scripts/local.sh logs     show the logs
set -euo pipefail

# shellcheck source=scripts/lib/common.sh
. "$(dirname "$0")/lib/common.sh"

readonly PROJECT=speedtest-local

# A browser on this computer uploads far faster than any real connection (12 Gbit/s
# was measured), and would be refused by the server's limit of 10 requests a second.
# Only this local site gets a higher limit. The tests use the server's value.
export REQUEST_RATE=200r/s

usage() {
  sed -n '2,9s/^# \{0,1\}//p' "$0"
}

action="${1:-}"
case "${action}" in
  start | stop | reset | status | logs) ;;
  *)
    usage
    exit 2
    ;;
esac

load_versions
use_local_settings
use_public_docker_config

case "${action}" in
  start)
    compose "${PROJECT}" up --build --detach --wait --wait-timeout 120 librespeed nginx ||
      fail "The site did not become healthy. See: bash scripts/local.sh logs"
    log "Ready: https://${PUBLIC_ADDRESS}:${HTTPS_PORT}/"
    log "Your browser warns about the certificate, because it is self-signed. That is expected."
    ;;
  stop) compose "${PROJECT}" stop ;;
  reset) compose "${PROJECT}" --profile emulator down --volumes --remove-orphans ;;
  status) compose "${PROJECT}" ps ;;
  logs) compose "${PROJECT}" logs --timestamps --tail 200 ;;
esac
