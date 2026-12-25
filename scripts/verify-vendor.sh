#!/usr/bin/env bash
# Fails if a copied LibreSpeed file was changed, removed or added.
set -euo pipefail

# shellcheck source=scripts/lib/common.sh
. "$(dirname "$0")/lib/common.sh"

if command -v sha256sum >/dev/null 2>&1; then
  checksum=(sha256sum)
else
  checksum=(shasum -a 256)
fi

cd "${PROJECT_ROOT}/vendor"
"${checksum[@]}" --check --quiet librespeed.sha256 ||
  fail "vendor/librespeed differs from the published release."

listed="$(awk '{ $1 = ""; print substr($0, 2) }' librespeed.sha256 | LC_ALL=C sort)"
present="$(find librespeed -type f | LC_ALL=C sort)"
[ "${listed}" = "${present}" ] || {
  diff <(printf '%s\n' "${listed}") <(printf '%s\n' "${present}") >&2 || true
  fail "vendor/librespeed has files that are not in the published release."
}
log "LibreSpeed files match the published release."
