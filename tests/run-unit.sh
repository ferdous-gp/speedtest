#!/usr/bin/env bash
# Runs unit tests in pinned Docker images.
#
#   bash tests/run-unit.sh [--coverage] <test file>...
#
# *.test.mjs run on Node, *.bats on bats, *.tftest.hcl on Terraform.
# Tests run without a network, so none can reach AWS.
set -euo pipefail

# shellcheck source=scripts/lib/common.sh
. "$(dirname "$0")/../scripts/lib/common.sh"
# shellcheck source=scripts/lib/tools.sh
. "${PROJECT_ROOT}/scripts/lib/tools.sh"

MINIMUM_LINE_COVERAGE=80

coverage=no
node_files=()
bats_files=()
terraform_files=()

require_tests() {
  local file="$1" pattern="$2"
  [ -f "${PROJECT_ROOT}/${file}" ] || fail "Test file not found: ${file}"
  grep -Eq "${pattern}" "${PROJECT_ROOT}/${file}" || fail "No tests in ${file}"
}

for argument in "$@"; do
  case "${argument}" in
    --coverage) coverage=yes ;;
    *.test.mjs)
      require_tests "${argument}" '^[[:space:]]*(test|it)\('
      node_files+=("${argument}")
      ;;
    *.bats)
      require_tests "${argument}" '^@test '
      bats_files+=("${argument}")
      ;;
    *.tftest.hcl)
      require_tests "${argument}" '^run "'
      terraform_files+=("${argument}")
      ;;
    *) fail "Not a known test file type: ${argument}" ;;
  esac
done

if [ $((${#node_files[@]} + ${#bats_files[@]} + ${#terraform_files[@]})) -eq 0 ]; then
  fail "Name at least one test file."
fi
if [ "${coverage}" = yes ] && [ ${#node_files[@]} -eq 0 ]; then
  fail "--coverage applies only to *.test.mjs files."
fi

load_versions
use_public_docker_config

run_node_tests() {
  local options=(--test)
  if [ "${coverage}" = yes ]; then
    options+=(
      --experimental-test-coverage
      "--test-coverage-include=docker/nginx/page/*.js"
      "--test-coverage-lines=${MINIMUM_LINE_COVERAGE}"
    )
  fi
  docker run --rm --network none --volume "${PROJECT_ROOT}:/project:ro" \
    --workdir /project "${NODE_IMAGE}" node "${options[@]}" "${node_files[@]}"
}

run_bats_tests() {
  build_shell_test_image || fail "Could not build the shell test image."
  docker run --rm --network none --volume "${PROJECT_ROOT}:/project:ro" \
    "${SHELL_TEST_IMAGE}" "${bats_files[@]}"
}

run_terraform_tests() {
  local file module
  for file in "${terraform_files[@]}"; do
    module="$(basename "$(dirname "$(dirname "${file}")")")"
    log "Terraform module: ${module}"
    terraform_init "${module}" >/dev/null || fail "terraform init failed for ${module}"
    terraform_run "${module}" none test -filter="tests/$(basename "${file}")"
  done
}

if [ ${#node_files[@]} -gt 0 ]; then run_node_tests; fi
if [ ${#bats_files[@]} -gt 0 ]; then run_bats_tests; fi
if [ ${#terraform_files[@]} -gt 0 ]; then run_terraform_tests; fi
