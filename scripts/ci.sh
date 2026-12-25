#!/usr/bin/env bash
# The code repository and the checks on AWS (CodeCommit and CodeBuild).
#
#   bash scripts/ci.sh create    create or change them, after a typed approval
#   bash scripts/ci.sh run       run the checks on what is on main there
#
# See docs/operations/checks-on-aws.md first. Neither command touches the site.
set -euo pipefail

# shellcheck source=scripts/lib/common.sh
. "$(dirname "$0")/lib/common.sh"
# shellcheck source=scripts/lib/tools.sh
. "${PROJECT_ROOT}/scripts/lib/tools.sh"
# shellcheck source=scripts/lib/aws.sh
. "${PROJECT_ROOT}/scripts/lib/aws.sh"

readonly PROJECT=speedtest-checks

create() {
  mkdir -p "${STATE_FOLDER}"
  chmod 0700 "${STATE_FOLDER}"
  terraform_init ci >/dev/null || fail "terraform init failed"
  if ! plan ci -var "aws_account_id=${ACCOUNT}" -var "region=${REGION}"; then
    log "Nothing to change"
    return
  fi
  approve "This applies exactly the plan shown above, to account ${ACCOUNT}." "ci"
  apply ci
  log "Next: push the code. See docs/operations/checks-on-aws.md."
}

run_checks() {
  local id state attempt
  id="$(aws_cli codebuild start-build --project-name "${PROJECT}" --query build.id --output text)" ||
    fail "Could not start the checks. Was 'bash scripts/ci.sh create' done?"
  log "Started ${id}"
  log "Log: CloudWatch log group /speedtest/checks, stream ${id#*:}"
  for attempt in $(seq 1 "${BUILD_ATTEMPTS:-360}"); do
    sleep "${POLL_SECONDS:-10}"
    # One failed answer is no reason to stop watching.
    state="$(aws_cli codebuild batch-get-builds --ids "${id}" \
      --query 'builds[0].[buildStatus,resolvedSourceVersion]' --output text)" || state=IN_PROGRESS
    case "${state}" in
      SUCCEEDED*)
        log "The checks passed on AWS for commit ${state##*[[:space:]]}"
        return
        ;;
      IN_PROGRESS*) ;;
      *) fail "The checks did not pass on AWS: ${state}" ;;
    esac
  done
  fail "No result after ${attempt} attempts. The checks may still be running: ${id}"
}

case "${1:-}" in
  create | run) ;;
  *) fail "Use: bash scripts/ci.sh create|run" ;;
esac
load_versions
use_public_docker_config
connect_to_aws
if [ "$1" = create ]; then create; else run_checks; fi
