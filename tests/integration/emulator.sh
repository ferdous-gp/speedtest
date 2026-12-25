#!/usr/bin/env bash
# Applies infra/site to LocalStack, compares the result, and destroys it.
#
# LocalStack is an emulator. A pass here proves the Terraform code and its API
# calls, never that real AWS behaves the same way.
#
# It cannot reach a real account: every container gets dummy credentials and the
# LocalStack address, and sits on a Docker network with no way out.
set -euo pipefail
# shellcheck source=tests/integration/lib.sh
. "$(dirname "$0")/lib.sh"

readonly STATE=/cache/emulator/terraform.tfstate
readonly ACCOUNT=000000000000
readonly REGION=us-east-1
readonly LOG_GROUP=/speedtest/site
readonly REGISTRY="${ACCOUNT}.dkr.ecr.${REGION}.amazonaws.com"
readonly NGINX_DIGEST="${REGISTRY}/speedtest/nginx@sha256:1111111111111111111111111111111111111111111111111111111111111111"
readonly LIBRESPEED_DIGEST="${REGISTRY}/speedtest/librespeed@sha256:2222222222222222222222222222222222222222222222222222222222222222"

# Read by terraform_run in scripts/lib/tools.sh.
# shellcheck disable=SC2034
TERRAFORM_EXTRA_ARGS=("${EMULATOR_ENVIRONMENT[@]}")

site_terraform() {
  local action="$1"
  shift
  terraform_run site "${EMULATOR_NETWORK}" "${action}" -state="${STATE}" "$@"
}

clear_state() {
  docker run --rm --volume "${TERRAFORM_CACHE_VOLUME}:/cache" --entrypoint sh \
    "${TERRAFORM_IMAGE}" -c 'rm -rf /cache/emulator && mkdir -p /cache/emulator'
}

trap stop_site EXIT
stop_site
start_emulator
terraform_init site >/dev/null || fail "terraform init failed"
clear_state

ami="$(emulator_aws ec2 describe-images --query 'Images[0].ImageId' --output text)"
variables=(
  -var "aws_account_id=${ACCOUNT}"
  -var "region=${REGION}"
  -var "alert_email=alerts@example.com"
  -var "ami_id=${ami}"
  -var "server_os_release=${SERVER_OS_RELEASE}"
  -var "server_docker_package=${SERVER_DOCKER_PACKAGE}"
  -var "server_compose_version=${SERVER_COMPOSE_VERSION}"
  -var "server_compose_sha256=${SERVER_COMPOSE_SHA256}"
  -var "release_id=emulator"
  -var "nginx_image=${NGINX_DIGEST}"
  -var "librespeed_image=${LIBRESPEED_DIGEST}"
  -var "enable_budget=false"
  # LocalStack 4.14.0 answers with an error when Terraform reads a tagged alarm.
  -var "tags={}"
)

log "Applying infra/site to LocalStack"
# As scripts/deploy.sh does it: save a plan, then apply exactly that plan.
site_terraform plan -input=false -no-color -out=/cache/emulator/site.tfplan "${variables[@]}" >/dev/null ||
  fail "terraform plan failed"
site_terraform apply -input=false -no-color /cache/emulator/site.tfplan |
  grep -E '^(Apply complete|aws_[a-z_.]+.*Creation complete)' ||
  fail "terraform apply failed"

second_plan="$(site_terraform plan -input=false -no-color "${variables[@]}")" ||
  fail "terraform plan failed after the apply"
# LocalStack never reports a server's security group, so Terraform wants to add it
# again. That one difference is expected here; any other is an error.
planned_changes="$(printf '%s\n' "${second_plan}" |
  sed -n -E 's/^ +(-\/\+|\+\/-|[~+-]) +([^ ]+( "[^ ]+" "[^ ]+")?).*/\1 \2/p')"
group_id="$(emulator_aws ec2 describe-security-groups \
  --filters Name=group-name,Values=speedtest-server \
  --query 'SecurityGroups[0].GroupId' --output text)" ||
  fail "could not read the security group's id"
if [ "${planned_changes}" != "~ update
~ resource \"aws_instance\" \"server\"
~ vpc_security_group_ids
+ \"${group_id}\"," ]; then
  printf '%s\n' "${second_plan}" >&2
  fail "a second plan wants unexpected changes; see above"
fi
pass "a second plan finds nothing to change, except the server's security group that LocalStack does not report"

instance="$(site_terraform output -raw instance_id)"
address="$(site_terraform output -raw public_address)"

expect "the Elastic IP points at the server" "${instance}" \
  "$(emulator_aws ec2 describe-addresses --public-ips "${address}" \
    --query 'Addresses[0].InstanceId' --output text)"
expect "server type" "t4g.small" \
  "$(emulator_aws ec2 describe-instances --instance-ids "${instance}" \
    --query 'Reservations[0].Instances[0].InstanceType' --output text)"
# LocalStack lists a server's security group on its network interface only.
group="$(emulator_aws ec2 describe-instances --instance-ids "${instance}" \
  --query 'Reservations[0].Instances[0].NetworkInterfaces[0].Groups[].GroupId' --output text)"
expect "only ports 80 and 443 are open" "80 443" \
  "$(emulator_aws ec2 describe-security-group-rules \
    --filters "Name=group-id,Values=${group}" \
    --query 'sort_by(SecurityGroupRules[?!IsEgress], &FromPort)[].FromPort' \
    --output text | tr '\t' ' ')"

startup_data="$(emulator_aws ec2 describe-instance-attribute --instance-id "${instance}" \
  --attribute userData --query UserData.Value --output text)"
expect "the startup data is unpacked to a valid script" "#!/bin/bash" \
  "$(printf '%s' "${startup_data}" | docker run --rm --interactive --entrypoint sh \
    "${TERRAFORM_IMAGE}" -c 'base64 -d | gunzip >/tmp/s && sh -n /tmp/s && head -n 1 /tmp/s')"

expect "the release record" "RELEASE_ID=emulator
NGINX_IMAGE=${NGINX_DIGEST}
LIBRESPEED_IMAGE=${LIBRESPEED_DIGEST}" \
  "$(emulator_aws ssm get-parameter --name /speedtest/release \
    --query Parameter.Value --output text)"
expect "logs are kept for 14 days" 14 \
  "$(emulator_aws logs describe-log-groups --log-group-name-prefix "${LOG_GROUP}" \
    --query 'logGroups[0].retentionInDays' --output text)"
expect "alarms" "speedtest-rate-limited speedtest-server-errors speedtest-traffic-daily-stop speedtest-traffic-hourly-stop speedtest-traffic-warning speedtest-unhealthy" \
  "$(emulator_aws cloudwatch describe-alarms \
    --query 'sort(MetricAlarms[].AlarmName)' --output text | tr '\t' ' ')"
expect "alarms that stop the server" "speedtest-traffic-daily-stop speedtest-traffic-hourly-stop" \
  "$(emulator_aws cloudwatch describe-alarms \
    --query "sort(MetricAlarms[?contains(AlarmActions, 'arn:aws:automate:${REGION}:ec2:stop')].AlarmName)" \
    --output text | tr '\t' ' ')"
expect "email subscription" "email alerts@example.com" \
  "$(emulator_aws sns list-subscriptions \
    --query 'Subscriptions[0].[Protocol,Endpoint]' --output text | tr '\t' ' ')"

log "Sending a known log event"
event="emulator-check-$(date +%s)"
emulator_aws logs create-log-stream --log-group-name "${LOG_GROUP}" --log-stream-name check
emulator_aws logs put-log-events --log-group-name "${LOG_GROUP}" --log-stream-name check \
  --log-events "timestamp=$(($(date +%s) * 1000)),message=${event}" >/dev/null
expect "the known log event is found" "${event}" \
  "$(emulator_aws logs filter-log-events --log-group-name "${LOG_GROUP}" \
    --filter-pattern "\"${event}\"" --query 'events[0].message' --output text)"

log "Destroying it again"
site_terraform destroy -input=false -auto-approve -no-color "${variables[@]}" | tail -n 1
left_in_state="$(terraform_run site "${EMULATOR_NETWORK}" state list -state="${STATE}")" ||
  fail "could not read the Terraform state"
expect "nothing is left in the Terraform state" "" "${left_in_state}"
expect "no server is left running" "" \
  "$(emulator_aws ec2 describe-instances \
    --filters Name=instance-state-name,Values=pending,running,stopping,stopped \
    --query 'Reservations[].Instances[].InstanceId' --output text)"
expect "no Elastic IP is left" "" \
  "$(emulator_aws ec2 describe-addresses --query 'Addresses[].AllocationId' --output text)"
expect "no alarm is left" "" \
  "$(emulator_aws cloudwatch describe-alarms --query 'MetricAlarms[].AlarmName' --output text)"

# Asked every time, so the list stays true if the pinned version ever changes.
not_supported() {
  local what="$1" answer
  shift
  if answer="$(emulator_aws "$@" 2>&1)"; then
    fail "LocalStack now answers for ${what}. Add those resources to this test."
  fi
  case "${answer}" in
    *"not included"* | *"not yet implemented"* | *"not implemented"* | *"501"* | *"license"*)
      printf 'NOT TESTED  %s (LocalStack does not offer it)\n' "${what}"
      ;;
    *) fail "Unexpected answer for ${what}: ${answer}" ;;
  esac
}
not_supported "aws_ecr_repository, aws_ecr_lifecycle_policy (all of infra/registry)" \
  ecr describe-repositories
not_supported "aws_budgets_budget, aws_budgets_budget_action, and the budget role that belongs to them" \
  budgets describe-budgets --account-id "${ACCOUNT}"

printf 'NOT TESTED  resource tags (LocalStack fails on tagged alarms)\n'

finished "Emulator test (LocalStack, not real AWS)"
