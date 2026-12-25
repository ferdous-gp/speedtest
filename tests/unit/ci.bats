#!/usr/bin/env bats
# scripts/ci.sh with stand-ins for aws and docker. The tests have no network.
# Variables inside a stand-in are its own, so single quotes are meant.
# shellcheck disable=SC2016
bats_require_minimum_version 1.5.0

setup() {
  load stand-ins
  refuse_outside_commands
  export HOME="${BATS_TEST_TMPDIR}" DOCKER_HOST=unix:///stand-in
  export POLL_SECONDS=0 BUILD_ATTEMPTS=3 PLAN=2 BUILD="SUCCEEDED	abc123"
  COPY="${BATS_TEST_TMPDIR}/copy"
  mkdir -p "${COPY}"
  cp -R /project/scripts /project/infra /project/versions.env "${COPY}/"
  rm -rf "${COPY}"/infra/*/.terraform
  cd "${COPY}" || return 1
  printf 'aws_account_id = "111122223333"\nalert_email = "someone@site.test"\n' >infra/site/site.tfvars
  stand_in aws '
    case "$*" in
      *get-caller-identity*) echo 111122223333 ;;
      *export-credentials*) printf "AWS_ACCESS_KEY_ID=stand-in\nAWS_SECRET_ACCESS_KEY=stand-in\n" ;;
      *start-build*) echo speedtest-checks:1 ;;
      *batch-get-builds*) echo "${BUILD}" ;;
      *) echo "unexpected call: $*" >&2; exit 97 ;;
    esac'
  stand_in docker '
    case "$*" in
      info | *mkdir* | *" init "* | *" apply "*) ;;
      *" plan "*) exit "${PLAN}" ;;
      *" show "*) echo "the plan" ;;
      *) echo "unexpected call: $*" >&2; exit 97 ;;
    esac'
}

@test "create applies the shown plan after the typed approval" {
  run bash scripts/ci.sh create <<<"ci"
  [ "${status}" -eq 0 ]
  [[ "${output}" == *"the plan"* ]]
  called ' apply .*/state/ci.tfplan$'
}

@test "create changes nothing without the approval" {
  run bash scripts/ci.sh create <<<"yes"
  [ "${status}" -eq 1 ]
  not_called ' apply '
}

@test "create stops if the plan fails, or there is nothing to change" {
  PLAN=1 run bash scripts/ci.sh create <<<"ci"
  [ "${status}" -eq 1 ]
  PLAN=0 run bash scripts/ci.sh create <<<"ci"
  [ "${status}" -eq 0 ]
  [[ "${output}" == *"Nothing to change"* ]]
  not_called ' apply '
}

@test "run reports the commit that passed" {
  run bash scripts/ci.sh run
  [ "${status}" -eq 0 ]
  [[ "${output}" == *"passed on AWS for commit abc123"* ]]
}

@test "run fails if the checks fail or never finish" {
  BUILD="FAILED	abc123" run bash scripts/ci.sh run
  [ "${status}" -eq 1 ]
  [[ "${output}" == *"did not pass on AWS"* ]]
  BUILD="IN_PROGRESS	abc123" run bash scripts/ci.sh run
  [ "${status}" -eq 1 ]
  [[ "${output}" == *"No result after 3 attempts"* ]]
}

@test "an unknown command does nothing" {
  run bash scripts/ci.sh deploy
  [ "${status}" -eq 1 ]
  not_called '^aws'
}
