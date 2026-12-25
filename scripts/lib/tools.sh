# shellcheck shell=bash
# Runs pinned tools from their images. Sourced after common.sh.
# No container here receives AWS credentials or anything from ~/.aws.

TERRAFORM_CACHE_VOLUME=speedtest-terraform-cache
SHELL_TEST_IMAGE=speedtest-shell-tests:local

# terraform_run <module: registry|site|ci> <docker network> <terraform arguments...>
# The module folder is mounted read-only. Providers and Terraform's working data
# live in a Docker volume, not in the project.
terraform_run() {
  local module="$1" network="$2"
  shift 2
  docker run --rm --network "${network}" \
    --volume "${PROJECT_ROOT}/infra:/infra:ro" \
    --volume "${PROJECT_ROOT}/scripts:/scripts:ro" \
    --volume "${PROJECT_ROOT}/docker:/docker:ro" \
    --volume "${TERRAFORM_CACHE_VOLUME}:/cache" \
    --env TF_DATA_DIR="/cache/${module}" \
    --env TF_PLUGIN_CACHE_DIR=/cache/plugins \
    --env TF_IN_AUTOMATION=1 \
    --env CHECKPOINT_DISABLE=1 \
    --env AWS_EC2_METADATA_DISABLED=true \
    ${TERRAFORM_EXTRA_ARGS[@]+"${TERRAFORM_EXTRA_ARGS[@]}"} \
    --workdir "/infra/${module}" \
    "${TERRAFORM_IMAGE}" "$@"
}

# Downloads the providers named in the committed lock file. Needs the internet.
terraform_init() {
  docker run --rm --volume "${TERRAFORM_CACHE_VOLUME}:/cache" \
    --entrypoint mkdir "${TERRAFORM_IMAGE}" -p /cache/plugins ||
    fail "Could not prepare the Terraform cache volume."
  terraform_run "$1" bridge init -backend=false -input=false -lockfile=readonly
}

build_shell_test_image() {
  docker build --quiet \
    --build-arg AMAZON_LINUX_IMAGE="${AMAZON_LINUX_IMAGE}" \
    --build-arg BATS_IMAGE="${BATS_IMAGE}" \
    --build-arg SERVER_OS_RELEASE="${SERVER_OS_RELEASE}" \
    --file "${PROJECT_ROOT}/tests/shell.Dockerfile" \
    --tag "${SHELL_TEST_IMAGE}" "${PROJECT_ROOT}/tests" >/dev/null
}
