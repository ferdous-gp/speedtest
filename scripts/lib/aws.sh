# shellcheck shell=bash
# Shared by the scripts that work with the real AWS account: deploy.sh,
# smoke-aws.sh, start-server.sh and ci.sh. Sourced after common.sh and tools.sh.
#
# They use the person's own AWS sign-in through the `aws` command on this computer.
# Credentials are passed to Terraform's container as variables and never written down.

SITE_SETTINGS="${PROJECT_ROOT}/infra/site/site.tfvars"
STATE_FOLDER="${PROJECT_ROOT}/state"

# setting <name> [default]: a value from infra/site/site.tfvars.
setting() {
  local found
  found="$(sed -n "s/^ *$1 *= *\"\(.*\)\".*/\1/p" "${SITE_SETTINGS}")"
  printf '%s' "${found:-${2:-}}"
}

# approve <what will happen> <words to type>
approve() {
  local answer=""
  printf '\n%s\nType "%s" to approve, or anything else to stop: ' "$1" "$2"
  read -r answer || true
  printf '\n'
  [ "${answer}" = "$2" ] || fail "Not approved. Stopped here."
}

aws_cli() {
  AWS_PAGER="" aws --region "${REGION}" "$@"
}

# Reads the settings and makes sure the sign-in belongs to the expected account.
connect_to_aws() {
  local account
  command -v aws >/dev/null 2>&1 || fail "The AWS command line tool is not installed."
  [ -f "${SITE_SETTINGS}" ] ||
    fail "Copy infra/site/site.tfvars.example to infra/site/site.tfvars and fill it in."
  ACCOUNT="$(setting aws_account_id)"
  REGION="$(setting region us-east-1)"
  [ -n "${ACCOUNT}" ] && [ "${ACCOUNT}" != 123456789012 ] ||
    fail "Set your own aws_account_id in infra/site/site.tfvars."
  case "$(setting alert_email)" in
    "" | *@example.com) fail "Set your own alert_email in infra/site/site.tfvars." ;;
  esac
  account="$(aws_cli sts get-caller-identity --query Account --output text)" ||
    fail "Not signed in to AWS."
  [ "${account}" = "${ACCOUNT}" ] ||
    fail "Signed in to account ${account}, but site.tfvars names ${ACCOUNT}."
  log "AWS account ${ACCOUNT}, Region ${REGION}"
}

# aws_terraform <module> <arguments...>: Terraform with the person's credentials.
aws_terraform() (
  credentials="$(aws configure export-credentials --format env-no-export)" ||
    fail "Could not read the AWS credentials."
  while IFS='=' read -r name value; do
    case "${name}" in
      AWS_ACCESS_KEY_ID | AWS_SECRET_ACCESS_KEY | AWS_SESSION_TOKEN) export "${name}=${value}" ;;
    esac
  done <<<"${credentials}"
  # Read by terraform_run. Names only, so no value appears in a process list.
  # shellcheck disable=SC2034
  TERRAFORM_EXTRA_ARGS=(
    --env AWS_ACCESS_KEY_ID --env AWS_SECRET_ACCESS_KEY --env AWS_SESSION_TOKEN
    --volume "${STATE_FOLDER}:/state"
  )
  module="$1"
  shift
  terraform_run "${module}" bridge "$@"
)

# plan <module> <arguments...>: saves the plan and shows it. Gives 0 if there is
# something to change and 1 if there is not.
PLAN_TEXT=""
plan() {
  local module="$1" result=0
  shift
  aws_terraform "${module}" plan -input=false -no-color -detailed-exitcode \
    -state="/state/${module}.tfstate" -out="/state/${module}.tfplan" "$@" >/dev/null || result=$?
  case "${result}" in
    0) return 1 ;;
    2) ;;
    *) fail "terraform plan failed for ${module}. Nothing was changed." ;;
  esac
  PLAN_TEXT="$(aws_terraform "${module}" show -no-color "/state/${module}.tfplan")" ||
    fail "Could not read the saved plan."
  printf '%s\n' "${PLAN_TEXT}"
}

apply() {
  aws_terraform "$1" apply -input=false -no-color -state="/state/$1.tfstate" "/state/$1.tfplan" ||
    fail "terraform apply failed for $1. Keep the state folder, fix the cause and run this again."
  rm -f "${STATE_FOLDER}/$1.tfplan"
}

site_output() {
  aws_terraform site output -state=/state/site.tfstate -raw "$1"
}

# on_server <instance id> <command>: runs it through Systems Manager and prints
# what it wrote. No port is opened. Gives 1 if the command failed, 2 if the server
# cannot be reached or gives no answer in time. SERVER_EXIT_CODE is then the command's
# own exit code, or empty if it is not known.
SERVER_EXIT_CODE=""
on_server() {
  local instance="$1" command="$2" id state attempt
  SERVER_EXIT_CODE=""
  id="$(aws_cli ssm send-command --instance-ids "${instance}" \
    --document-name AWS-RunShellScript --parameters "commands=[\"${command}\"]" \
    --query Command.CommandId --output text 2>/dev/null)" || return 2
  for attempt in $(seq 1 "${SERVER_COMMAND_ATTEMPTS:-90}"); do
    sleep "${POLL_SECONDS:-5}"
    state="$(aws_cli ssm get-command-invocation --command-id "${id}" \
      --instance-id "${instance}" --query Status --output text 2>/dev/null)" || state=Pending
    case "${state}" in
      Success | Failed)
        aws_cli ssm get-command-invocation --command-id "${id}" --instance-id "${instance}" \
          --query StandardOutputContent --output text || return 2
        [ "${state}" = Success ] && return 0
        aws_cli ssm get-command-invocation --command-id "${id}" --instance-id "${instance}" \
          --query StandardErrorContent --output text >&2 || true
        # Read by deploy.sh.
        # shellcheck disable=SC2034
        SERVER_EXIT_CODE="$(aws_cli ssm get-command-invocation --command-id "${id}" --instance-id "${instance}" \
          --query ResponseCode --output text)" || SERVER_EXIT_CODE=""
        return 1
        ;;
      Pending | InProgress | Delayed) ;;
      *) return 2 ;;
    esac
  done
  log "No answer from the server after ${attempt} attempts" >&2
  return 2
}

# wait_for_site <address> <attempts>
wait_for_site() {
  local attempt
  for attempt in $(seq 1 "$2"); do
    if curl --insecure --silent --fail --output /dev/null --max-time 5 \
      "https://$1/backend/empty.php"; then
      log "The site answers"
      return 0
    fi
    [ "${attempt}" -eq "$2" ] || sleep "${POLL_SECONDS:-5}"
  done
  return 1
}
