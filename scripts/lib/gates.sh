# shellcheck shell=bash
# The short checks of scripts/check.sh. Sourced after tests/integration/lib.sh, with
# the project root as the current folder.

check_pins() {
  bash scripts/check-pins.sh
  bash scripts/verify-vendor.sh
}

check_lint() {
  local module
  # Each script is listed, so a new folder cannot be missed by accident.
  # shellcheck disable=SC2046
  docker run --rm --network none --volume "${PROJECT_ROOT}:/project:ro" --workdir /project \
    "${SHELLCHECK_IMAGE}" --external-sources $(find scripts tests -name '*.sh' -o -name '*.bats' -o -name '*.bash' -o -path '*/server-stand-ins/*' -o -path '*/git-hooks/*')
  pass "shellcheck"
  terraform_run site none fmt -check -diff -recursive /infra
  pass "terraform fmt"
  for module in registry site ci; do
    terraform_init "${module}" >/dev/null
    terraform_run "${module}" none validate -no-color
    pass "terraform validate: ${module}"
  done
  docker run --rm --network none --volume "${PROJECT_ROOT}/infra:/data:ro" \
    "${TFLINT_IMAGE}" --recursive --config=/data/.tflint.hcl
  pass "tflint"
}

check_unit_tests() {
  bash tests/run-unit.sh --coverage tests/unit/worker-guard.test.mjs tests/unit/status.test.mjs
  bash tests/run-unit.sh tests/unit/scan-report.test.mjs
  bash tests/run-unit.sh tests/unit/update.bats tests/unit/startup.bats \
    tests/unit/checks.bats tests/unit/deploy.bats tests/unit/pre-push.bats tests/unit/ci.bats
  bash tests/run-unit.sh infra/registry/tests/registry.tftest.hcl infra/site/tests/site.tftest.hcl \
    infra/ci/tests/ci.tftest.hcl
}

check_server() {
  bash tests/integration/server.sh
  bash tests/integration/cloudwatch-logs.sh
}

check_images() {
  local image found
  site build librespeed nginx
  for image in "${NGINX_IMAGE}" "${LIBRESPEED_IMAGE}"; do
    expect "${image} is for ARM servers" "linux/arm64" \
      "$(docker image inspect --format '{{.Os}}/{{.Architecture}}' "${image}")"
    # Key files are small. Large files are left out, because encryption libraries
    # contain the words that a key file starts with.
    found="$(docker run --rm --network none --user root --entrypoint sh "${image}" -c '
      find / -xdev \( -name "*.tfstate*" -o -name "*.tfvars" -o -name ".env" -o -name "*.key" \) -print
      find / -xdev -type f -size -64k -exec grep -lE -e "^-----BEGIN [A-Z ]*PRIVATE KEY" {} + || true')"
    expect "${image} holds no secret" "" "${found}"
  done
}
