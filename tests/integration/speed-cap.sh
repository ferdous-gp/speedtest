#!/usr/bin/env bash
# One visitor with 4 download streams, as the page uses. Shows that the cap works
# and that nginx holds almost nothing in memory. It says nothing about the speed
# of a real network, because none is involved.
set -euo pipefail
# shellcheck source=tests/integration/lib.sh
. "$(dirname "$0")/lib.sh"

readonly SECONDS_MEASURED=12

trap stop_site EXIT
stop_site
start_site

# memory_mib <service>
memory_mib() {
  docker stats --no-stream --format '{{.MemUsage}}' "$(container_id "$1")" |
    awk '{ value = $1 + 0; if ($1 ~ /GiB/) value *= 1024; if ($1 ~ /KiB/) value /= 1024; printf "%.1f", value }'
}

results="${WORK_DIR}/speed-cap"
rm -rf "${results}"
mkdir -p "${results}"

idle="$(memory_mib nginx)"
client_shell "for n in 1 2 3 4; do curl -ksS -m ${SECONDS_MEASURED} -o /dev/null -w '%{http_code} %{size_download} %{time_total}\n' https://nginx/backend/garbage.php 2>/dev/null & done; wait; true" \
  >"${results}/streams" &
client_job=$!

highest=0
lowest=100000
while kill -0 "${client_job}" 2>/dev/null; do
  now="$(memory_mib nginx)"
  highest="$(awk -v a="${highest}" -v b="${now}" 'BEGIN { print (b > a ? b : a) }')"
  lowest="$(awk -v a="${lowest}" -v b="${now}" 'BEGIN { print (b < a ? b : a) }')"
done
wait "${client_job}" || fail "The download client failed."

expect "all 4 streams were accepted" 4 "$(grep -c '^200 ' "${results}/streams" || true)"
speed="$(awk '{ bytes += $2; if ($3 > seconds) seconds = $3 } END { printf "%.1f", bytes * 8 / seconds / 1000000 }' "${results}/streams")"
expect_between "one visitor's download speed in Mbit/s" 100 210 "${speed}"

log "nginx memory in MiB: idle ${idle}, lowest ${lowest}, highest ${highest}"
expect_between "nginx memory growth during the test, in MiB" 0 20 \
  "$(awk -v a="${highest}" -v b="${idle}" 'BEGIN { d = a - b; print (d < 0 ? 0 : d) }')"

finished "Speed cap"
