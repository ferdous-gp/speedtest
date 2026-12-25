#!/usr/bin/env bash
# Container and HTTP smoke test in plain Docker: healthy start, page, redirect,
# test endpoints, what must not be served, and recovery after a crash.
set -euo pipefail
# shellcheck source=tests/integration/lib.sh
. "$(dirname "$0")/lib.sh"

trap stop_site EXIT
bash "${PROJECT_ROOT}/scripts/verify-vendor.sh"
stop_site
start_site

for service in librespeed nginx; do
  expect "${service} is healthy" healthy \
    "$(docker inspect --format '{{.State.Health.Status}}' "$(container_id "${service}")")"
done

page="$(client https://nginx/)"
expect_match "page loads and has the Start button" 'id="start-button"' "${page}"
expect_match "page answers on this computer's port" 'id="start-button"' \
  "$(curl --insecure --silent --show-error --max-time 20 "https://127.0.0.1:${HTTPS_PORT}/")"

expect "HTTP redirects to HTTPS" "301 https://127.0.0.1:${HTTPS_PORT}/some/page?x=1" \
  "$(client --output /dev/null --write-out '%{http_code} %{redirect_url}' 'http://nginx/some/page?x=1')"
expect "a forged Host header does not change the redirect" "https://127.0.0.1:${HTTPS_PORT}/" \
  "$(client --output /dev/null --write-out '%{redirect_url}' --header 'Host: example.com' http://nginx/)"

expect "empty.php answers a ping" 200 \
  "$(client --output /dev/null --write-out '%{http_code}' https://nginx/backend/empty.php)"
expect "empty.php accepts a 20 MB upload" 200 \
  "$(client_shell 'head -c 20971520 /dev/urandom | curl -ksS -o /dev/null -w "%{http_code}" -H "Content-Type: application/octet-stream" --data-binary @- https://nginx/backend/empty.php')"
expect_match "getIP.php returns the visitor's address" '"processedString":"[0-9.]+"' \
  "$(client https://nginx/backend/getIP.php)"
expect "garbage.php sends data" 200 \
  "$(client --output /dev/null --write-out '%{http_code}' --max-time 5 --range 0-1000 https://nginx/backend/garbage.php || true)"

for path in results/telemetry.php results/ stability.html index-classic.html \
  backend/getIP_ipInfo_apikey.php backend/geoip2.phar healthz; do
  expect "/${path} is not served" 404 \
    "$(client --output /dev/null --write-out '%{http_code}' "https://nginx/${path}")"
done

# The nginx image carries the server's own files. They are there, but not for visitors.
expect "the nginx image has the server's files" \
  "certificate.sh compose.aws.yaml compose.server.yaml renew-certificate.sh startup.sh update.sh" \
  "$(site exec -T nginx ls /opt/speedtest-server | tr '\n' ' ' | sed 's/ $//')"
expect "they are not in the web folder" "" \
  "$(site exec -T nginx find /srv/site -name '*.sh' -o -name 'compose*' -o -type l)"
for path in update.sh compose.server.yaml speedtest-server/update.sh opt/speedtest-server/update.sh \
  ../../opt/speedtest-server/update.sh %2e%2e/%2e%2e/opt/speedtest-server/update.sh \
  images/../../../opt/speedtest-server/update.sh; do
  # nginx answers 400 to a path that tries to leave the web folder.
  expect_match "https /${path} is not served" '^(400|404)$' \
    "$(client --path-as-is --output /dev/null --write-out '%{http_code}' "https://nginx/${path}")"
  expect_match "http /${path} is not served" '^(301|400)$' \
    "$(client --path-as-is --output /dev/null --write-out '%{http_code}' "http://nginx/${path}")"
done

expect_match "TLS 1.1 is refused" 'refused' \
  "$(client --tls-max 1.1 --output /dev/null https://nginx/ >/dev/null 2>&1 && echo accepted || echo refused)"

# A crash, not "docker kill", because Docker does not restart what a person stopped.
for service in librespeed nginx; do
  id="$(container_id "${service}")"
  before="$(docker inspect --format '{{.RestartCount}}' "${id}")"
  pid="$(docker inspect --format '{{.State.Pid}}' "${id}")"
  docker run --rm --pid host --entrypoint kill "${NGINX_BASE_IMAGE}" -9 "${pid}"
  started=${SECONDS}
  while [ "$(docker inspect --format '{{.RestartCount}}' "${id}")" = "${before}" ]; do
    [ $((SECONDS - started)) -lt 30 ] || fail "${service} was not restarted after a crash"
    sleep 1
  done
  wait_until_healthy "${service}" 60 || fail "${service} did not become healthy after a crash"
  pass "${service} recovers after a crash (within $((SECONDS - started)) s)"
done
expect "the site answers after both crashes" 200 \
  "$(client --output /dev/null --write-out '%{http_code}' https://nginx/backend/empty.php)"

finished "Smoke test"
