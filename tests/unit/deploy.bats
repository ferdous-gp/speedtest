#!/usr/bin/env bats
# scripts/deploy.sh and scripts/start-server.sh with stand-ins for aws, docker and
# curl. The tests have no network, so none can reach a real account.
# Variables inside a stand-in are its own, so single quotes are meant.
# shellcheck disable=SC2016
bats_require_minimum_version 1.5.0

ACCOUNT=111122223333
N=$(printf 'a%.0s' {1..64})
L=$(printf 'b%.0s' {1..64})

setup() {
  load stand-ins
  refuse_outside_commands
  export WORLD="${BATS_TEST_TMPDIR}/world" HOME="${BATS_TEST_TMPDIR}"
  export POLL_SECONDS=0 SITE_ATTEMPTS=2 ALARM_ATTEMPTS=3 SERVER_COMMAND_ATTEMPTS=3
  export N L ACCOUNT DOCKER_HOST=unix:///stand-in
  COPY="${BATS_TEST_TMPDIR}/copy"
  mkdir -p "${WORLD}" "${COPY}/docs/security" "${COPY}/reports"
  cp -R /project/scripts /project/docker /project/infra /project/versions.env /project/.gitignore "${COPY}/"
  rm -rf "${COPY}"/infra/*/.terraform "${COPY}/infra/site/site.tfvars"
  cd "${COPY}" || return 1

  sed -i 's/^SERVER_AMI_ID=.*/SERVER_AMI_ID=ami-0123456789abcdef0/' versions.env
  printf 'aws_account_id = "%s"\nalert_email = "someone@site.test"\n' "${ACCOUNT}" >infra/site/site.tfvars
  printf -- '- Status: approved by A Person on 2026-01-31\n' >docs/security/accepted-risks.md
  # The real one needs the site. It is not part of these tests.
  echo 'echo "smoke-aws.sh" >>"${CALLS}"' >scripts/smoke-aws.sh
  git init --quiet
  commit_all
  passed_checks

  # What the account and the server look like. Tests change these files.
  echo "${ACCOUNT}" >"${WORLD}/account"
  echo vpc-1 >"${WORLD}/vpc"
  echo create >"${WORLD}/plan"
  echo stopped >"${WORLD}/state"
  echo OK >"${WORLD}/hourly"
  record old >"${WORLD}/record"
  record old >"${WORLD}/running"
  grep '^SERVER_' versions.env >"${WORLD}/server.env"
  mkdir "${WORLD}/home"
  cp scripts/server/*.sh docker/compose.server.yaml docker/compose.aws.yaml "${WORLD}/home/"
  # The update itself has its own tests. Here it only runs.
  export AFTER_UPDATE=true

  # A command for the server really runs, with the server folders replaced. The
  # server cannot be reached if $WORLD/running is missing.
  stand_in aws '
    on_server() {
      local command
      command="$(sed -n "s/^commands=\[\"\([^\"\\]*\)\"\]\$/\1/p" "${WORLD}/command")"
      [ -n "${command}" ] || { echo "not a valid JSON list" >&2; exit 97; }
      [ "${command}" != /opt/speedtest/update.sh ] || command="${AFTER_UPDATE}"
      command="${command//\/opt\/speedtest/${WORLD}/home}"
      command="${command//\/etc\/speedtest/${WORLD}}"
      sh -c "${command//\/var\/lib\/speedtest\/current-release/${WORLD}/running}"
    }
    case "$*" in
      *"get-caller-identity"*) cat "${WORLD}/account" ;;
      *"describe-vpcs"*) cat "${WORLD}/vpc" ;;
      *"ec2 describe-images"*) printf "arm64\tal2023-ami-2023.1-kernel-arm64\n" ;;
      *"iam get-role"*) exit 0 ;;
      *"export-credentials"*) printf "AWS_ACCESS_KEY_ID=stand-in\nAWS_SECRET_ACCESS_KEY=stand-in\n" ;;
      *"get-login-password"*) echo stand-in ;;
      *"ecr describe-images"*)
        name=nginx digest="${N}"
        case "$*" in *librespeed*) name=librespeed digest="${L}" ;; esac
        [ -f "${WORLD}/pushed-${name}" ] || { echo "ImageNotFoundException" >&2; exit 254; }
        echo "sha256:${digest}" ;;
      *"ssm get-parameter"*) cat "${WORLD}/record" ;;
      *"send-command"*)
        [ -f "${WORLD}/running" ] || exit 254
        while [ "$1" != --parameters ]; do shift; done
        printf "%s\n" "$2" >"${WORLD}/command"
        code=0
        on_server >"${WORLD}/output" 2>"${WORLD}/errors" || code=$?
        echo "${code}" >"${WORLD}/code"
        if [ "${code}" -eq 0 ]; then echo Success; else echo Failed; fi >"${WORLD}/status"
        echo command-1 ;;
      *"--query Status"*) if [ -e "${WORLD}/no-answer" ]; then echo InProgress; else cat "${WORLD}/status"; fi ;;
      *"--query ResponseCode"*) cat "${WORLD}/code" ;;
      *"StandardOutputContent"*) cat "${WORLD}/output" ;;
      *"StandardErrorContent"*) cat "${WORLD}/errors" ;;
      *"describe-instances"*) cat "${WORLD}/state" ;;
      *"get-metric-statistics"*) echo 101000000000 ;;
      *"traffic-hourly-stop"*) head -n 1 "${WORLD}/hourly"; [ "$(wc -l <"${WORLD}/hourly")" -le 1 ] || sed -i 1d "${WORLD}/hourly" ;;
      *"traffic-daily-stop"*) echo ALARM ;;
      *"start-instances"*) exit 0 ;;
      *) echo "unexpected call: $*" >&2; exit 97 ;;
    esac'
  stand_in docker '
    case "$1" in
      info | tag | pull) exit 0 ;;
      # Like the real one, it reads the password. If it did not, the command that
      # sends it could fail, depending on which of the two is faster.
      login) [ "$(cat)" = stand-in ] ;;
      push) case "$*" in *librespeed*) touch "${WORLD}/pushed-librespeed" ;; *) touch "${WORLD}/pushed-nginx" ;; esac ;;
      image) case "$*" in *librespeed*) echo id-librespeed ;; *) echo id-nginx ;; esac ;;
      run)
        plan="$(cat "${WORLD}/plan")"
        case "$*" in
          *"show -no-color"*) echo "  # aws_instance.server ${plan}" ;;
          *" plan "*) [ "${plan}" = nothing ] || exit 2 ;;
          *"output "*instance_id*) echo i-1 ;;
          *"output "*public_address*) echo 203.0.113.10 ;;
          *"output "*release_parameter*) echo /speedtest/release ;;
          *" init "* | *" apply "* | *mkdir*) ;;
          *) echo "unexpected call: $*" >&2; exit 97 ;;
        esac ;;
      *) echo "unexpected call: $*" >&2; exit 97 ;;
    esac'
  stand_in curl 'exit 0'
}

record() {
  printf 'RELEASE_ID=%s\nNGINX_IMAGE=r/nginx@sha256:%s\nLIBRESPEED_IMAGE=r/librespeed@sha256:%s\n' "$1" "$1" "$1"
}

commit_all() {
  git add --all
  git -c user.name=test -c user.email=test@example.com commit --quiet --message test
}

passed_checks() {
  printf 'COMMIT=%s\nSTATE=committed\nNGINX_ID=id-nginx\nLIBRESPEED_ID=id-librespeed\n' \
    "$(git rev-parse HEAD)" >reports/checked.env
}

# deploy <typed answers...>
deploy() {
  printf '%s\n' "$@" >"${WORLD}/answers"
  run bash scripts/deploy.sh <"${WORLD}/answers"
  # bats shows this only if the test fails.
  echo "${output}"
}

refused_before_aws() {
  [ "${status}" -ne 0 ]
  [[ "${output}" == *"$1"* ]]
  not_called '^aws '
}

@test "a first deployment runs in the approved order" {
  echo "will be created" >"${WORLD}/plan"
  deploy registry push apply
  [ "${status}" -eq 0 ]
  [ "$(grep -oE '^docker push|terraform.* apply .*(registry|site).tfplan|^smoke-aws.sh' "${CALLS}" |
    sed -E 's/^terraform.* .state.(registry|site).tfplan$/apply \1/' | uniq | tr '\n' ',')" \
    = "apply registry,docker push,apply site,smoke-aws.sh," ]
  not_called 'send-command'
  grep -q "nginx@sha256:${N}" "state/releases/$(git rev-parse HEAD).env"
  grep -q 'Checks on AWS: passed' reports/deployments/*.md
  # Nothing here may end up in git, or the next deployment would be refused.
  [ -z "$(git status --porcelain)" ]
}

@test "an update of a running server goes through Systems Manager" {
  echo "will be updated in-place" >"${WORLD}/plan"
  deploy registry push apply
  [ "${status}" -eq 0 ]
  called 'send-command .*/opt/speedtest/update.sh'
}

@test "without approval nothing is pushed or applied" {
  deploy no
  [ "${status}" -ne 0 ]
  not_called ' apply '
  not_called '^docker push'
  deploy registry no
  [ "${status}" -ne 0 ]
  not_called '^docker push'
  deploy registry push no
  [ "${status}" -ne 0 ]
  not_called ' apply .*site.tfplan'
}

@test "it refuses without checks for exactly this commit and these images" {
  rm reports/checked.env
  deploy
  refused_before_aws "Run scripts/check.sh first"
  passed_checks
  sed -i 's/id-nginx/another-id/' reports/checked.env
  deploy
  refused_before_aws "not the ones that were checked"
  passed_checks
  sed -i 's/^COMMIT=.*/COMMIT=older/' reports/checked.env
  deploy
  refused_before_aws "did not pass for commit"
}

@test "it refuses work that is not committed" {
  echo "# change" >>versions.env
  deploy
  refused_before_aws "not committed"
}

@test "only the workflow's own notes may be uncommitted" {
  mkdir aidlc
  echo note >aidlc/notes.md
  deploy no
  [[ "${output}" != *"not committed"* ]]
  called '^aws .*get-caller-identity'
  : >"${CALLS}"
  echo note >notes.md
  deploy
  refused_before_aws "not committed"
}

@test "it refuses without a server image" {
  sed -i 's/^SERVER_AMI_ID=.*/SERVER_AMI_ID=/' versions.env
  commit_all
  passed_checks
  deploy
  refused_before_aws "SERVER_AMI_ID"
}

@test "it refuses while any risk is not approved" {
  printf -- '- Status: not yet approved\n' >>docs/security/accepted-risks.md
  commit_all
  passed_checks
  deploy
  refused_before_aws "1 of 2 risks"
  sed "s/^- Status:.*/- Status: not yet approved/" /project/docs/security/accepted-risks.md >docs/security/accepted-risks.md
  commit_all
  passed_checks
  deploy
  refused_before_aws "0 of "
}

@test "it refuses another account, and an account without a default network" {
  echo 999999999999 >"${WORLD}/account"
  deploy
  [ "${status}" -ne 0 ]
  [[ "${output}" == *"999999999999"* ]]
  echo "${ACCOUNT}" >"${WORLD}/account"
  echo None >"${WORLD}/vpc"
  deploy
  [ "${status}" -ne 0 ]
  [[ "${output}" == *"no default VPC"* ]]
  not_called '^docker (push|run .* (plan|apply))'
}

@test "the server is not replaced while the release record is wrong" {
  echo "must be replaced" >"${WORLD}/plan"
  record failed >"${WORLD}/record"
  deploy registry push apply
  [ "${status}" -ne 0 ]
  [[ "${output}" == *"does not name what is running"* ]]
  not_called ' apply .*site.tfplan'
  record old >"${WORLD}/record"
  deploy registry push apply
  [ "${status}" -eq 0 ]
}

@test "if the server cannot be reached, the person confirms what was running" {
  echo "must be replaced" >"${WORLD}/plan"
  rm "${WORLD}/running"
  deploy registry push wrong apply
  [ "${status}" -ne 0 ]
  not_called ' apply .*site.tfplan'
  deploy registry push old apply
  [ "${status}" -eq 0 ]
}

# An earlier release that can be gone back to. The current commit has other files.
earlier_release() {
  EARLIER="$(git rev-parse HEAD)"
  mkdir -p state/releases
  record old >"state/releases/${EARLIER}.env"
  touch "${WORLD}/pushed-nginx" "${WORLD}/pushed-librespeed"
  echo "# later change" >>docker/compose.server.yaml
  commit_all
  echo "will be updated in-place" >"${WORLD}/plan"
}

go_back() {
  run bash scripts/deploy.sh --back-to "$1" <<<apply
}

@test "going back uses the recorded images and pushes nothing" {
  earlier_release
  go_back "${EARLIER}"
  [ "${status}" -eq 0 ]
  called 'nginx_image=r/nginx@sha256:old'
  not_called '^docker push'
}

@test "it stops before changing the site when the server has other versions" {
  sed -i 's/^SERVER_DOCKER_PACKAGE=.*/SERVER_DOCKER_PACKAGE=docker-1.0.0-1.amzn2023/' "${WORLD}/server.env"
  local plan
  # Also when Terraform sees nothing to change. It then asks only for the push.
  for plan in "will be updated in-place" nothing; do
    echo "${plan}" >"${WORLD}/plan"
    if [ "${plan}" = nothing ]; then deploy push; else deploy registry push apply; fi
    [ "${status}" -ne 0 ]
    [[ "${output}" == *"SERVER_DOCKER_PACKAGE: the server has 'docker-1.0.0-1.amzn2023'"*"new SERVER_AMI_ID"* ]]
    [[ "${output}" == *"The site was not changed"* ]]
  done
  not_called ' apply .*site.tfplan'
  not_called 'send-command .*update.sh'
}

@test "other versions are fine when the server is replaced" {
  sed -i 's/^SERVER_COMPOSE_VERSION=.*/SERVER_COMPOSE_VERSION=v1.0.0/' "${WORLD}/server.env"
  echo "must be replaced" >"${WORLD}/plan"
  deploy registry push apply
  [ "${status}" -eq 0 ]
  not_called 'send-command .*server.env'
}

@test "a server that cannot be reached does not count as having the right versions" {
  rm "${WORLD}/running"
  echo "will be updated in-place" >"${WORLD}/plan"
  deploy registry push apply
  [ "${status}" -ne 0 ]
  [[ "${output}" == *"could not be compared"*"start-server.sh"*"The site was not changed"* ]]
  not_called ' apply .*site.tfplan'
}

@test "going back only warns about other versions" {
  sed -i 's/^SERVER_OS_RELEASE=.*/SERVER_OS_RELEASE=2023.1.20230101/' "${WORLD}/server.env"
  earlier_release
  go_back "${EARLIER}"
  [ "${status}" -eq 0 ]
  [[ "${output}" == *"WARNING: "*"SERVER_OS_RELEASE: the server has '2023.1.20230101'"* ]]
  called 'send-command .*/opt/speedtest/update.sh'
}

@test "a deployment fails when the server's files are not those of the release" {
  echo "will be updated in-place" >"${WORLD}/plan"
  AFTER_UPDATE="echo changed >>/opt/speedtest/compose.server.yaml; rm /opt/speedtest/startup.sh" \
    deploy registry push apply
  [ "${status}" -ne 0 ]
  [[ "${output}" == *"not the ones of release"*": compose.server.yaml startup.sh"*"Run the same command again"* ]]
  grep -q 'FAILED' reports/deployments/*.md
  not_called '^smoke-aws.sh'
}

@test "going back compares the server with the older release's files" {
  earlier_release
  # The server still has the newer file after the update.
  AFTER_UPDATE="echo '# later change' >>/opt/speedtest/compose.server.yaml" go_back "${EARLIER}"
  [ "${status}" -ne 0 ]
  [[ "${output}" == *"not the ones of release ${EARLIER}: compose.server.yaml"* ]]
  # A release whose commit is not here cannot be confirmed either.
  record old >state/releases/unknown.env
  go_back unknown
  [ "${status}" -ne 0 ]
  [[ "${output}" == *"Commit unknown is not in this copy"* ]]
  not_called '^smoke-aws.sh'
}

@test "a server that is lost during the comparison is not a success" {
  echo "will be updated in-place" >"${WORLD}/plan"
  AFTER_UPDATE="rm /var/lib/speedtest/current-release" deploy registry push apply
  [ "${status}" -ne 0 ]
  [[ "${output}" == *"its files could not be compared"* ]]
  not_called '^smoke-aws.sh'
}

@test "a failed update says exactly what is known about the site" {
  echo "will be updated in-place" >"${WORLD}/plan"
  AFTER_UPDATE="exit 1" deploy registry push apply
  [ "${status}" -ne 0 ]
  [[ "${output}" == *"still runs its previous release"*"--back-to"* ]]
  AFTER_UPDATE="exit 2" deploy registry push apply
  [ "${status}" -ne 0 ]
  [[ "${output}" == *"THE SITE IS DOWN"* ]]
  [[ "${output}" != *"still runs"* ]]
  AFTER_UPDATE="exit 3" deploy registry push apply
  [ "${status}" -ne 0 ]
  [[ "${output}" == *"is running, but the server could not write that down"* ]]
  AFTER_UPDATE="exit 4" deploy registry push apply
  [ "${status}" -ne 0 ]
  [[ "${output}" == *"NOT KNOWN"* ]]
  AFTER_UPDATE="touch ${WORLD}/no-answer" deploy registry push apply
  [ "${status}" -ne 0 ]
  [[ "${output}" == *"NOT KNOWN"* ]]
  [[ "${output}" != *"still runs"* ]]
  not_called '^smoke-aws.sh'
}

@test "an update needs its own approval when Terraform has nothing to change" {
  earlier_release
  echo nothing >"${WORLD}/plan"
  run bash scripts/deploy.sh --back-to "${EARLIER}" <<<no
  [ "${status}" -ne 0 ]
  not_called 'send-command .*update.sh'
  run bash scripts/deploy.sh --back-to "${EARLIER}" <<<update
  [ "${status}" -eq 0 ]
  called 'send-command .*update.sh'
}

@test "the start command waits for the hourly alarm and warns about the daily one" {
  printf 'ALARM\nALARM\nOK\n' >"${WORLD}/hourly"
  echo start >"${WORLD}/answers"
  run bash scripts/start-server.sh <"${WORLD}/answers"
  [ "${status}" -eq 0 ]
  [ "$(count_calls 'traffic-hourly-stop')" -eq 3 ]
  [[ "${output}" == *"101.0 GB"* ]]
  [[ "${output}" == *"WARNING: the daily alarm is still ALARM"* ]]
  called 'start-instances'
}

@test "the start command does not start the server too early or without approval" {
  echo ALARM >"${WORLD}/hourly"
  run bash scripts/start-server.sh <<<start
  [ "${status}" -ne 0 ]
  echo OK >"${WORLD}/hourly"
  run bash scripts/start-server.sh <<<no
  [ "${status}" -ne 0 ]
  not_called 'start-instances'
}
