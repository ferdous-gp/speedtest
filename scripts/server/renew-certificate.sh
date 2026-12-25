#!/usr/bin/env bash
# Replaces the certificate and makes nginx use it. Do this once a year.
#
#   sudo /opt/speedtest/renew-certificate.sh
#
# Visitors see a new certificate warning afterwards. Requests in progress continue.
set -euo pipefail

SPEEDTEST_HOME="${SPEEDTEST_HOME:-/opt/speedtest}"
SETTINGS_FILE="${SETTINGS_FILE:-/etc/speedtest/server.env}"
CERTIFICATE_DIR="${CERTIFICATE_DIR:-/etc/speedtest/tls}"
COMPOSE_PROJECT="${COMPOSE_PROJECT:-speedtest}"
HTTPS_PORT="${HTTPS_PORT:-443}"

say() {
  printf '{"timestamp":"%s","severity":"%s","service":"renew-certificate","message":"%s"}\n' \
    "$(date -u +%Y-%m-%dT%H:%M:%S+00:00)" "$1" "$2"
}

die() {
  say error "$1" >&2
  exit 1
}

[ -r "${SETTINGS_FILE}" ] || die "missing ${SETTINGS_FILE}"
# shellcheck source=/dev/null
. "${SETTINGS_FILE}"
[ -n "${PUBLIC_ADDRESS:-}" ] || die "PUBLIC_ADDRESS is not set in ${SETTINGS_FILE}"

bash "${SPEEDTEST_HOME}/certificate.sh" --replace "${PUBLIC_ADDRESS}" "${CERTIFICATE_DIR}" ||
  die "the certificate was not replaced; the old one is still in use"

nginx="$(docker ps --quiet \
  --filter "label=com.docker.compose.project=${COMPOSE_PROJECT}" \
  --filter "label=com.docker.compose.service=nginx")"
[ -n "${nginx}" ] || die "the new certificate is ready, but nginx is not running"
docker exec "${nginx}" nginx -s reload 2>/dev/null ||
  die "the new certificate is ready, but nginx could not load it"

wanted="$(openssl x509 -in "${CERTIFICATE_DIR}/server.crt" -noout -fingerprint -sha256)"
for _ in 1 2 3 4 5 6 7 8 9 10; do
  served="$(openssl s_client -connect "127.0.0.1:${HTTPS_PORT}" </dev/null 2>/dev/null |
    openssl x509 -noout -fingerprint -sha256 2>/dev/null)" || served=""
  if [ "${served}" = "${wanted}" ]; then
    say info "the site uses the new certificate"
    exit 0
  fi
  sleep 1
done
die "the site still uses the old certificate"
