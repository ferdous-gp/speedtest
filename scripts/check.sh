#!/usr/bin/env bash
# Runs every check before a deployment, in order, and stops at the first failure.
#
#   bash scripts/check.sh
#
# Needs only Docker and bash. Changes nothing in AWS and uses no AWS credentials.
# Takes about 10 minutes. The report is written to reports/check-report.md, and
# reports/checked.env tells scripts/deploy.sh which images passed.
set -euo pipefail

# shellcheck source=tests/integration/lib.sh
. "$(dirname "$0")/../tests/integration/lib.sh"
cd "${PROJECT_ROOT}"

readonly REPORTS="${PROJECT_ROOT}/reports"
readonly REPORT="${REPORTS}/check-report.md"
readonly CHECKED="${REPORTS}/checked.env"
export DOCKER_DEFAULT_PLATFORM=linux/arm64

rm -rf "${REPORTS}/checks" "${REPORTS}/scan"
rm -f "${REPORT}" "${CHECKED}"
mkdir -p "${REPORTS}/checks"

gate_number=0
rows=""
outcome="FAILED"

# gate <what> <where it runs> <command...>
gate() {
  local what="$1" where="$2" started=${SECONDS} log_file result=passed
  shift 2
  gate_number=$((gate_number + 1))
  log_file="${REPORTS}/checks/${gate_number}.log"
  printf '\n== %s. %s\n' "${gate_number}" "${what}"
  # A new shell, so that "stop at the first error" also works inside the command.
  if ! bash -euo pipefail -c '. tests/integration/lib.sh; . scripts/lib/gates.sh; "$@"' gate "$@" 2>&1 |
    tee "${log_file}"; then
    result=FAILED
  fi
  rows="${rows}| ${gate_number} | ${what} | ${where} | ${result} | $((SECONDS - started)) s |
"
  [ "${result}" = passed ] || fail "Check ${gate_number} failed: ${what}"
}

image_id() {
  docker image inspect --format '{{.Id}}' "$1" 2>/dev/null || echo "not built"
}

commit_state() {
  local commit
  commit="$(git rev-parse --verify --quiet HEAD 2>/dev/null)" || {
    echo "none uncommitted"
    return
  }
  if [ -z "$(uncommitted_changes)" ]; then
    echo "${commit} committed"
  else
    echo "${commit} uncommitted"
  fi
}

# The backquotes are Markdown, not commands.
# shellcheck disable=SC2016
write_report() {
  {
    printf '# Check report\n\n'
    printf -- '- Result: **%s**\n' "${outcome}"
    printf -- '- Finished: %s UTC\n' "$(date -u '+%Y-%m-%d %H:%M')"
    printf -- '- Git commit: %s\n' "$(commit_state)"
    printf -- '- nginx image: `%s`\n' "$(image_id "${NGINX_IMAGE}")"
    printf -- '- LibreSpeed image: `%s`\n\n' "$(image_id "${LIBRESPEED_IMAGE}")"
    printf '| # | Check | Ran on | Result | Time |\n|---|---|---|---|---|\n%s\n' "${rows}"
    printf '## Measured\n\n'
    cat "${REPORTS}"/checks/*.log 2>/dev/null |
      grep -E '\(measured |page loaded in|"download-speed"|all files|startup.sh took' | sed 's/^/- /' || true
    printf '\nSpeeds here prove that the limit works. No real network was involved.\n\n'
    printf '## Not tested by the emulator\n\n'
    cat "${REPORTS}"/checks/*.log 2>/dev/null | sed -n 's/^NOT TESTED  /- /p'
    printf '\n## Known vulnerabilities that do not stop the checks\n\n'
    printf 'They have no fix yet, or are Medium or lower. Every one is listed in `reports/scan/`.\n\n'
    cat "${REPORTS}"/checks/*.log 2>/dev/null | sed -n -e 's/^SCAN  /- /p' -e 's/^OPEN  /  - /p'
    printf '\n## Real AWS\n\n'
    printf 'Nothing ran on real AWS. These are proven only by a deployment: a real server start,\n'
    printf 'the 5 minute recovery, 100 Mbit/s over the internet, ECR, Parameter Store, Session\n'
    printf 'Manager, alarm and budget emails, the automatic stops, CodeCommit and CodeBuild.\n\n'
    printf '## Versions\n\n```\n'
    grep -E '^[A-Z]' versions.env
    printf '```\n'
  } >"${REPORT}"
  printf '\nReport: %s\n' "${REPORT}"
}
trap write_report EXIT

gate "Versions are pinned, LibreSpeed is unmodified" "This computer" check_pins
gate "No secrets in the files" "This computer" bash scripts/check-secrets.sh
gate "Format and lint" "Docker" check_lint
gate "Unit tests and page script coverage" "Docker, AWS replaced by stand-ins" check_unit_tests
gate "Images build for ARM and hold no secrets" "Docker" check_images
tested_nginx="$(image_id "${NGINX_IMAGE}")"
tested_librespeed="$(image_id "${LIBRESPEED_IMAGE}")"
gate "Known vulnerabilities in the images" "Docker, with the current list from the internet" bash scripts/scan-images.sh
gate "Containers start, answer and recover" "Docker" bash tests/integration/smoke.sh
gate "Limits for each visitor" "Docker" bash tests/integration/limits.sh
gate "Speed cap" "Docker" bash tests/integration/speed-cap.sh
gate "Chromium and Firefox" "Docker" bash tests/integration/browser.sh
gate "Load and logs" "Docker" bash tests/integration/load-and-logs.sh
gate "Server scripts: install, update, return, logs" "Docker, AWS replaced by stand-ins and LocalStack" check_server
gate "Terraform apply and destroy" "LocalStack emulator" bash tests/integration/emulator.sh

[ "$(image_id "${NGINX_IMAGE}")" = "${tested_nginx}" ] &&
  [ "$(image_id "${LIBRESPEED_IMAGE}")" = "${tested_librespeed}" ] ||
  fail "The images changed while the checks were running. Run the checks again."

read -r commit state <<<"$(commit_state)"
printf 'COMMIT=%s\nSTATE=%s\nNGINX_ID=%s\nLIBRESPEED_ID=%s\n' \
  "${commit}" "${state}" "${tested_nginx}" "${tested_librespeed}" >"${CHECKED}"
outcome="all checks passed"
printf '\nAll checks passed.\n'
[ "${state}" = committed ] ||
  echo "The work is not committed, so scripts/deploy.sh will not accept these results."
