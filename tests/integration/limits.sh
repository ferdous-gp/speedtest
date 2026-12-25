#!/usr/bin/env bash
# Proxy rules: per-visitor limits, fixed download size, body limit, headers.
set -euo pipefail
# shellcheck source=tests/integration/lib.sh
. "$(dirname "$0")/lib.sh"

trap stop_site EXIT
stop_site
start_site

count() {
  printf '%s\n' "$2" | grep -c "^$1\$" || true
}

# --- small requests: 40 at once, then 10 a second
codes="$(client_shell 'curl -ksS -o /dev/null -w "%{http_code}\n" "https://nginx/backend/empty.php?n=[1-150]"')"
expect_between "a burst of 150 pings: accepted" 40 80 "$(count 200 "${codes}")"
expect_between "a burst of 150 pings: refused with 429" 70 110 "$(count 429 "${codes}")"

expect "the visitor is served again after waiting" 200 \
  "$(client_shell 'curl -ksS -o /dev/null "https://nginx/backend/empty.php?n=[1-150]"; sleep 3; curl -ksS -o /dev/null -w "%{http_code}" https://nginx/backend/empty.php')"

# --- downloads: 12 at once after the first, then 20 a minute
forget_visitors
codes="$(client_shell 'curl -ksS -I -o /dev/null -w "%{http_code}\n" "https://nginx/backend/garbage.php?n=[1-20]"')"
expect "a burst of 20 downloads: accepted" 13 "$(count 200 "${codes}")"
expect "a burst of 20 downloads: refused with 429" 7 "$(count 429 "${codes}")"

forget_visitors
codes="$(client_shell 'for n in 1 2 3 4 5 6 7; do curl -ksS -m 3 -o /dev/null -w "%{http_code}\n" https://nginx/backend/garbage.php 2>/dev/null & done; wait' || true)"
expect "7 downloads at once: 5 run" 5 "$(count 200 "${codes}")"
expect "7 downloads at once: 2 are refused with 429" 2 "$(count 429 "${codes}")"

# One visitor uses up its limit and stays connected; another arrives meanwhile.
forget_visitors
blocked="$(docker run --detach --rm --network "${TEST_PROJECT}_app" --entrypoint bash \
  "${LIBRESPEED_IMAGE}" -c 'curl -ksS -I -o /dev/null "https://nginx/backend/garbage.php?n=[1-20]"; sleep 30')"
sleep 2
expect "another visitor is not affected" 200 \
  "$(client --head --output /dev/null --write-out '%{http_code}' https://nginx/backend/garbage.php)"
refused="$(docker exec "${blocked}" curl -ksS -i https://nginx/backend/garbage.php)"
docker stop --time 0 "${blocked}" >/dev/null
expect_match "a refused visitor gets HTTP 429" 'HTTP/1.1 429' "${refused}"
expect_match "a refused visitor is told to wait" '[Rr]etry-[Aa]fter: 60' "${refused}"
expect_match "the refusal is readable" 'Too many requests' "${refused}"

# --- always 100 MB, uncompressed, whatever the visitor asks for
forget_visitors
for asked in 1 1024; do
  expect "asking for ${asked} MB still gives 100 MB" "200 104857600" \
    "$(client --output /dev/null --write-out '%{http_code} %{size_download}' "https://nginx/backend/garbage.php?ckSize=${asked}")"
done
expect "test data is not compressed" "" \
  "$(client --head --header 'Accept-Encoding: gzip, br' https://nginx/backend/garbage.php | grep -i '^content-encoding' || true)"
expect_match "page text is compressed" 'gzip' \
  "$(client --head --header 'Accept-Encoding: gzip' https://nginx/speedtest.js | grep -i '^content-encoding' || true)"

# --- body limit, methods
expect "an upload over 25 MB is refused" 413 \
  "$(client_shell 'head -c 27262976 /dev/zero | curl -ksS -o /dev/null -w "%{http_code}" -H "Expect: 100-continue" --data-binary @- https://nginx/backend/empty.php')"
expect "other methods are refused" 403 \
  "$(client --output /dev/null --write-out '%{http_code}' --request DELETE https://nginx/backend/empty.php)"

# --- a visitor cannot pretend to have another address
answer="$(client --header 'X-Real-IP: 203.0.113.10' --header 'X-Forwarded-For: 203.0.113.10' \
  --header 'Client-IP: 203.0.113.10' --header 'CF-Connecting-IPv6: 2001:db8::1' \
  'https://nginx/backend/getIP.php?isp=true')"
expect_match "the visitor's real address is returned" '"processedString":"[0-9.]+"' "${answer}"
expect "forged address headers are ignored" "" \
  "$(printf '%s' "${answer}" | grep -E '203\.0\.113\.10|2001:db8' || true)"

finished "Proxy limits"
