#!/usr/bin/env bash
# One visitor running a full speed test, with the same requests as the page:
# address, 4 downloads for 12 seconds, 10 pings, 3 upload streams for 12 seconds.
# Runs inside a container and prints one HTTP status per request.
#
# Uploads are held to about 1 Gbit/s in total, a fast home connection. Without
# that, a container sends at over 10 Gbit/s, which no real visitor can.
set -uo pipefail

readonly SITE="$1"
readonly UPLOAD_STREAM_RATE=41M
status() {
  curl -ksS -o /dev/null -w '%{http_code}\n' "$@" 2>/dev/null
}

status "${SITE}/backend/getIP.php"

for _ in 1 2 3 4; do
  status -m 12 "${SITE}/backend/garbage.php?ckSize=100" &
  sleep 0.3
done
wait

for _ in 1 2 3 4 5 6 7 8 9 10; do
  status "${SITE}/backend/empty.php"
done

head -c 20971520 /dev/zero >/tmp/block
upload() {
  local finish=$((SECONDS + 12))
  while [ "${SECONDS}" -lt "${finish}" ]; do
    status --limit-rate "${UPLOAD_STREAM_RATE}" -H 'Expect:' -H 'Content-Type: application/octet-stream' \
      --data-binary @/tmp/block "${SITE}/backend/empty.php"
  done
}
for _ in 1 2 3; do
  upload &
done
wait
