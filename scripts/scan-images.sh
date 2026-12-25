#!/usr/bin/env bash
# Looks for known vulnerabilities in the two built images. Fails if a High or
# Critical one already has a fix. The others are listed in reports/scan/.
#
#   bash scripts/scan-images.sh
#
# Needs the internet for the current list of vulnerabilities. The scanner reads
# exported files, so it gets no access to Docker, and it has no network while it
# reads them.
set -euo pipefail

# shellcheck source=scripts/lib/common.sh
. "$(dirname "$0")/lib/common.sh"
load_versions
use_local_settings
use_public_docker_config

readonly CACHE_VOLUME=speedtest-scan-cache
readonly RESULTS="${PROJECT_ROOT}/reports/scan"
mkdir -p "${RESULTS}" "${WORK_DIR}"
FOLDER="$(mktemp -d "${WORK_DIR}/scan.XXXXXX")"
readonly FOLDER
trap 'rm -rf "${FOLDER}"' EXIT

grype() {
  docker run --rm --volume "${CACHE_VOLUME}:/cache" --env GRYPE_DB_CACHE_DIR=/cache \
    --env GRYPE_DB_AUTO_UPDATE=false --env GRYPE_CHECK_FOR_APP_UPDATE=false "$@"
}

log "Updating the list of known vulnerabilities"
grype "${GRYPE_IMAGE}" db update --quiet || fail "Could not update the list of vulnerabilities."

result=0
for name in nginx librespeed; do
  image="${NGINX_IMAGE}"
  [ "${name}" = nginx ] || image="${LIBRESPEED_IMAGE}"
  docker save --output "${FOLDER}/${name}.tar" "${image}" || fail "Could not export ${image}."
  chmod 0644 "${FOLDER}/${name}.tar"
  grype --network none --volume "${FOLDER}:/scan:ro" "${GRYPE_IMAGE}" \
    "docker-archive:/scan/${name}.tar" --quiet --output json >"${RESULTS}/${name}.json" ||
    fail "Could not scan ${image}."
  status=0
  docker run --rm --interactive --network none --volume "${PROJECT_ROOT}/scripts/lib:/lib-scripts:ro" \
    "${NODE_IMAGE}" node /lib-scripts/scan-report.mjs "${name}" \
    <"${RESULTS}/${name}.json" >"${FOLDER}/${name}.txt" || status=$?
  sed -n 's/^ALL   //p' "${FOLDER}/${name}.txt" >"${RESULTS}/${name}.txt"
  sed '/^ALL   /d' "${FOLDER}/${name}.txt"
  # 1 also means that the report could not be read. Then there is no SCAN line.
  grep -q '^SCAN  ' "${FOLDER}/${name}.txt" || fail "Could not read the scan of ${image}."
  [ "${status}" -eq 0 ] || result=1
done
[ "${result}" -eq 0 ] || fail "An image has a High or Critical vulnerability that can be fixed.
Update the image in versions.env, or the package versions in its Dockerfile."
