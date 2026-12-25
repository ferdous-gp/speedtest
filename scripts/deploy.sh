#!/usr/bin/env bash
# Deploys the checked images to AWS. Every change waits for a typed approval.
#
#   bash scripts/deploy.sh                        deploy the current commit
#   bash scripts/deploy.sh --back-to <release>    go back to an earlier release
#
# See docs/operations/deployment.md first. This changes a real AWS account and
# costs money.
set -euo pipefail

# shellcheck source=scripts/lib/common.sh
. "$(dirname "$0")/lib/common.sh"
# shellcheck source=scripts/lib/tools.sh
. "${PROJECT_ROOT}/scripts/lib/tools.sh"
# shellcheck source=scripts/lib/aws.sh
. "${PROJECT_ROOT}/scripts/lib/aws.sh"
cd "${PROJECT_ROOT}"

readonly RISKS=docs/security/accepted-risks.md
readonly CHECKED=reports/checked.env
readonly LOCAL_NGINX=speedtest-nginx:local
readonly LOCAL_LIBRESPEED=speedtest-librespeed:local

back_to=""
case "${1:-}" in
  "") ;;
  --back-to)
    back_to="${2:-}"
    [ -n "${back_to}" ] || fail "Name the release to go back to. See state/releases/."
    ;;
  *) fail "Unknown option: $1" ;;
esac

checked() {
  sed -n "s/^$1=//p" "${CHECKED}"
}

image_id() {
  docker image inspect --format '{{.Id}}' "$1" 2>/dev/null || echo missing
}

# ---- 1. Refuse early, before AWS is contacted ----

check_risks() {
  local entries approved
  [ -f "${RISKS}" ] || fail "${RISKS} is missing."
  entries="$(grep -c '^- Status:' "${RISKS}" || true)"
  approved="$(grep -cE '^- Status: approved by .+ on [0-9]{4}-[0-9]{2}-[0-9]{2}$' "${RISKS}" || true)"
  [ "${entries}" -gt 0 ] && [ "${entries}" = "${approved}" ] ||
    fail "${approved} of ${entries} risks in ${RISKS} are approved. All must be."
}

check_commit_and_images() {
  local commit
  commit="$(git rev-parse --verify --quiet HEAD)" || fail "Nothing is committed yet."
  [ -z "$(uncommitted_changes)" ] || fail "There are changes that are not committed."
  [ -f "${CHECKED}" ] || fail "Run scripts/check.sh first."
  [ "$(checked COMMIT)" = "${commit}" ] && [ "$(checked STATE)" = committed ] ||
    fail "The checks did not pass for commit ${commit}. Run scripts/check.sh again."
  [ "$(checked NGINX_ID)" = "$(image_id "${LOCAL_NGINX}")" ] &&
    [ "$(checked LIBRESPEED_ID)" = "$(image_id "${LOCAL_LIBRESPEED}")" ] ||
    fail "The images on this computer are not the ones that were checked. Run scripts/check.sh again."
  RELEASE_ID="${commit}"
}

load_versions
[ -n "${SERVER_AMI_ID}" ] ||
  fail "SERVER_AMI_ID in versions.env is empty. See docs/operations/deployment.md."
check_risks
use_public_docker_config
if [ -n "${back_to}" ]; then
  [ -f "state/releases/${back_to}.env" ] || fail "No release ${back_to} in state/releases/."
  RELEASE_ID="${back_to}"
else
  check_commit_and_images
fi

# ---- 2. Look at the AWS account ----

connect_to_aws
REGISTRY="${ACCOUNT}.dkr.ecr.${REGION}.amazonaws.com"

vpc="$(aws_cli ec2 describe-vpcs --filters Name=is-default,Values=true \
  --query 'Vpcs[0].VpcId' --output text)" || fail "Could not list the networks (VPCs)."
[ "${vpc}" != None ] && [ -n "${vpc}" ] ||
  fail "This account has no default VPC in ${REGION}. Nothing was changed."
ami="$(aws_cli ec2 describe-images --image-ids "${SERVER_AMI_ID}" --owners amazon \
  --query 'Images[0].[Architecture,Name]' --output text)" || fail "Could not find ${SERVER_AMI_ID}."
case "${ami}" in
  arm64*al2023-ami-2023*) log "Server image: ${ami}" ;;
  *) fail "${SERVER_AMI_ID} is not an Amazon Linux 2023 ARM image from Amazon: ${ami}" ;;
esac
# CloudWatch needs this AWS-managed role to stop a server.
aws_cli iam get-role --role-name AWSServiceRoleForCloudWatchEvents >/dev/null 2>&1 ||
  fail "The automatic stops need a role that this account does not have yet. Create it once with:
  aws iam create-service-linked-role --aws-service-name events.amazonaws.com"

mkdir -p "${STATE_FOLDER}/releases"
chmod 0700 "${STATE_FOLDER}"
terraform_init registry >/dev/null || fail "terraform init failed"
terraform_init site >/dev/null || fail "terraform init failed"

# ---- 3. Images: registry, then push ----

REGISTRY_CONFIG=""
trap '[ -z "${REGISTRY_CONFIG}" ] || rm -rf "${REGISTRY_CONFIG}"' EXIT

sign_in_to_registry() {
  REGISTRY_CONFIG="$(mktemp -d "${WORK_DIR}/registry-config.XXXXXX")"
  aws_cli ecr get-login-password |
    DOCKER_CONFIG="${REGISTRY_CONFIG}" docker login --username AWS --password-stdin "${REGISTRY}" \
      >/dev/null 2>&1 || fail "Could not sign in to the image registry."
}

# digest_in_registry <name>: empty if this release has not been pushed.
digest_in_registry() {
  local answer
  if answer="$(aws_cli ecr describe-images --repository-name "speedtest/$1" \
    --image-ids "imageTag=${RELEASE_ID}" --query 'imageDetails[0].imageDigest' --output text 2>&1)"; then
    printf '%s' "${answer}"
  else
    case "${answer}" in
      *ImageNotFoundException*) ;;
      *) fail "Could not look in the registry: ${answer}" ;;
    esac
  fi
}

# push <name> <local image> <checked id>: prints the address with its digest.
push() {
  local repository="${REGISTRY}/speedtest/$1" digest pulled
  digest="$(digest_in_registry "$1")" || exit 1
  if [ -z "${digest}" ]; then
    docker tag "$2" "${repository}:${RELEASE_ID}"
    DOCKER_CONFIG="${REGISTRY_CONFIG}" docker push --quiet "${repository}:${RELEASE_ID}" >&2 ||
      fail "Could not push $1."
    digest="$(digest_in_registry "$1")" || exit 1
  fi
  [ -n "${digest}" ] || fail "The registry does not list $1 after the push."
  DOCKER_CONFIG="${REGISTRY_CONFIG}" docker pull --quiet --platform linux/arm64 \
    "${repository}@${digest}" >/dev/null || fail "Could not read $1 back from the registry."
  pulled="$(image_id "${repository}@${digest}")"
  [ "${pulled}" = "$3" ] || fail "The $1 image in the registry is not the one that was checked."
  printf '%s@%s' "${repository}" "${digest}"
}

if [ -n "${back_to}" ]; then
  nginx_image="$(sed -n 's/^NGINX_IMAGE=//p' "state/releases/${back_to}.env")"
  librespeed_image="$(sed -n 's/^LIBRESPEED_IMAGE=//p' "state/releases/${back_to}.env")"
  for image in "${nginx_image}" "${librespeed_image}"; do
    repository="${image%@*}"
    aws_cli ecr describe-images --repository-name "${repository#"${REGISTRY}/"}" \
      --image-ids "imageDigest=${image#*@}" >/dev/null ||
      fail "${image} is no longer in the registry. Build and check that commit again."
  done
else
  log "Planning the image registry"
  if plan registry -var "aws_account_id=${ACCOUNT}" -var "region=${REGION}"; then
    approve "This creates or changes the image registry shown above." "registry"
    apply registry
  fi
  approve "This uploads the two checked images as release ${RELEASE_ID}. It starts nothing." "push"
  sign_in_to_registry
  nginx_image="$(push nginx "${LOCAL_NGINX}" "$(checked NGINX_ID)")" || exit 1
  librespeed_image="$(push librespeed "${LOCAL_LIBRESPEED}" "$(checked LIBRESPEED_ID)")" || exit 1
fi

# ---- 4. Plan, approve and apply the site ----

# The release record must name what is running before the server may be replaced,
# or the new server would start on a release that failed.
check_record_before_replacement() {
  local instance parameter record running answer="" result=0
  instance="$(site_output instance_id)" || fail "Could not read the server's id."
  parameter="$(site_output release_parameter)" || fail "Could not read the release record's name."
  record="$(aws_cli ssm get-parameter --name "${parameter}" --query Parameter.Value --output text)" ||
    fail "Could not read the release record."
  running="$(on_server "${instance}" "cat /var/lib/speedtest/current-release")" || result=$?
  if [ "${result}" -eq 0 ]; then
    [ "$(grep _IMAGE= <<<"${running}")" = "$(grep _IMAGE= <<<"${record}")" ] ||
      fail "The release record does not name what is running, so the server must not be replaced yet.
Set the record right first with: bash scripts/deploy.sh --back-to <the running release>, without a new server image."
    return
  fi
  printf '\nThe server cannot be reached. The release record says:\n%s\n' "${record}"
  printf 'Look up the running release in the last file in reports/deployments/.\nType its release id: '
  read -r answer || true
  [ -n "${answer}" ] && [ "${answer}" = "$(sed -n 's/^RELEASE_ID=//p' <<<"${record}")" ] ||
    fail "That is not the release in the record. Nothing was changed."
}

# Docker, Compose and the Linux package release are installed only when a server is
# made. An update cannot change them, so a difference must not pass unnoticed.
# server.env on the server holds the versions it was made with. Going back only warns,
# because it must never be blocked.
check_server_versions() {
  local instance running name wanted found problem="" result=0
  instance="$(site_output instance_id)" || fail "Could not read the server's id."
  running="$(on_server "${instance}" "cat /etc/speedtest/server.env")" || result=$?
  if [ "${result}" -ne 0 ]; then
    problem="The server did not say which Docker, Compose and Linux versions it has, so they could not be compared.
If it was stopped, start it first with: bash scripts/start-server.sh"
  else
    for name in SERVER_OS_RELEASE SERVER_DOCKER_PACKAGE SERVER_COMPOSE_VERSION SERVER_COMPOSE_SHA256; do
      wanted="${!name}"
      found="$(sed -n "s/^${name}=//p" <<<"${running}")"
      [ "${found}" = "${wanted}" ] || problem="${problem}
  ${name}: the server has '${found}', versions.env has '${wanted}'"
    done
    [ -z "${problem}" ] || problem="These versions change only with a new server:${problem}
Choose a new SERVER_AMI_ID as well, or put the earlier versions back in versions.env.
See 'Update the system' in docs/operations/deployment.md."
  fi
  if [ -z "${problem}" ]; then
    log "The server has the Docker, Compose and Linux versions in versions.env"
  elif [ -n "${back_to}" ]; then
    log "WARNING: ${problem}"
  else
    fail "${problem}
The site was not changed."
  fi
}

log "Planning the site"
server_is_new=no
site_changes=no
if plan site -var-file=site.tfvars \
  -var "ami_id=${SERVER_AMI_ID}" -var "server_os_release=${SERVER_OS_RELEASE}" \
  -var "server_docker_package=${SERVER_DOCKER_PACKAGE}" \
  -var "server_compose_version=${SERVER_COMPOSE_VERSION}" \
  -var "server_compose_sha256=${SERVER_COMPOSE_SHA256}" \
  -var "release_id=${RELEASE_ID}" -var "nginx_image=${nginx_image}" \
  -var "librespeed_image=${librespeed_image}"; then
  site_changes=yes
  if grep -qE '# aws_instance\.server (must be|will be) (replaced|destroyed)' <<<"${PLAN_TEXT}"; then
    server_is_new=yes
    check_record_before_replacement
    log "WARNING: this replaces the server. The site is down for a few minutes and gets a new certificate."
  elif grep -q '# aws_instance\.server will be created' <<<"${PLAN_TEXT}"; then
    server_is_new=yes
  fi
fi
[ "${server_is_new}" = yes ] || check_server_versions
if [ "${site_changes}" = yes ]; then
  approve "This applies exactly the plan shown above, to account ${ACCOUNT}, for release ${RELEASE_ID}." "apply"
  apply site
else
  log "Terraform has nothing to change"
fi

# ---- 5. Start the release ----

# Says what is known about the site after a failed update, and never more than that.
# The codes are explained at the top of scripts/server/update.sh.
explain_failed_update() {
  local back="bash scripts/deploy.sh --back-to <the previous release>"
  case "${SERVER_EXIT_CODE}" in
    1) fail "The update failed. The site still runs its previous release and settings, but the release record
names ${RELEASE_ID}. Set it right with: ${back}" ;;
    2) fail "THE SITE IS DOWN. The update to ${RELEASE_ID} failed and the server could not go back by itself.
Try now: ${back}
If that fails too, see 'If the site is down after an update' in docs/operations/rollback.md." ;;
    3) fail "Release ${RELEASE_ID} is running, but the server could not write that down. Its disk may be full.
Fix that, then run the same command again. Do not go back." ;;
    *) fail "It is NOT KNOWN whether the site works. The server gave no clear answer, and the update may still be
running. Open https://${address}/ and wait a few minutes. Then run the same command again: it continues safely.
If it fails again, see 'If the site is down after an update' in docs/operations/rollback.md." ;;
  esac
}

address="$(site_output public_address)" || fail "Could not read the site's address."
instance="$(site_output instance_id)" || fail "Could not read the server's id."
if [ "${server_is_new}" = yes ]; then
  log "Waiting for the new server. This can take several minutes."
  wait_for_site "${address}" "${SITE_ATTEMPTS:-180}" ||
    fail "The site does not answer at https://${address}/. See docs/operations/deployment.md, 'If the first start fails'."
else
  # Without a change in Terraform nothing was approved yet.
  [ "${site_changes}" = yes ] ||
    approve "This runs the update to release ${RELEASE_ID} on the server. Expect a few seconds of downtime." "update"
  log "Updating the running server"
  result=0
  on_server "${instance}" "/opt/speedtest/update.sh" || result=$?
  [ "${result}" -eq 0 ] || explain_failed_update
fi

# ---- 6. Record and verify ----

# Compares the scripts and container settings on the server with this release's commit.
# Gives 1, and says what is wrong, if they are not the same.
check_server_files() {
  local paths path sum name expected="" names="" found different="" result=0
  paths="$(git ls-tree --name-only "${RELEASE_ID}" scripts/server/ \
    docker/compose.server.yaml docker/compose.aws.yaml 2>/dev/null)" && [ -n "${paths}" ] || {
    log "Commit ${RELEASE_ID} is not in this copy of the project, so the server's files cannot be compared."
    return 1
  }
  while read -r path; do
    name="${path##*/}"
    sum="$(git show "${RELEASE_ID}:${path}" | openssl dgst -sha256 -r)" || return 1
    expected="${expected}${sum%% *}  ${name}
"
    names="${names} ${name}"
  done <<<"${paths}"
  # A missing file makes sha256sum fail, but the others are still listed.
  found="$(on_server "${instance}" "cd /opt/speedtest && sha256sum${names}")" || result=$?
  if [ "${result}" -eq 2 ]; then
    log "The server cannot be reached, so its files could not be compared."
    return 1
  fi
  while read -r sum name; do
    [ -z "${name}" ] || grep -qxF "${sum}  ${name}" <<<"${found}" || different="${different} ${name}"
  done <<<"${expected}"
  if [ -n "${different}" ] || [ "${result}" -ne 0 ]; then
    log "These files on the server are not the ones of release ${RELEASE_ID}:${different}"
    return 1
  fi
  log "The scripts and container settings on the server are those of the release"
}

printf 'RELEASE_ID=%s\nNGINX_IMAGE=%s\nLIBRESPEED_IMAGE=%s\n' \
  "${RELEASE_ID}" "${nginx_image}" "${librespeed_image}" >"state/releases/${RELEASE_ID}.env"
mkdir -p reports/deployments
report="reports/deployments/$(date -u +%Y%m%d-%H%M%S).md"
write_report() {
  {
    printf '# Deployment\n\n- Finished: %s UTC\n' "$(date -u '+%Y-%m-%d %H:%M')"
    printf -- '- Release running: %s\n- nginx: %s\n- LibreSpeed: %s\n' \
      "${RELEASE_ID}" "${nginx_image}" "${librespeed_image}"
    printf -- '- Server: %s at %s, image %s\n' "${instance}" "${address}" "${SERVER_AMI_ID}"
    printf -- '- New server: %s\n- Checks on AWS: %s\n' "${server_is_new}" "$1"
  } >"${report}"
}
write_report "not finished"
# A new server gets its files from the startup data and may still be busy with them.
if [ "${server_is_new}" = no ] && ! check_server_files; then
  write_report "FAILED: the server's files were not confirmed"
  fail "The images run, but the server's scripts and container settings are not confirmed, so this
deployment is not done. Run the same command again. If it fails again, see docs/operations/rollback.md."
fi
if ! bash scripts/smoke-aws.sh; then
  write_report "FAILED"
  fail "The checks on AWS failed, so this deployment is not done. See docs/operations/rollback.md."
fi
write_report "passed"
log "Deployed ${RELEASE_ID} to https://${address}/. Report: ${report}"
[ "${server_is_new}" = no ] ||
  log "New server: do the stop test in docs/operations/deployment.md before you share the address,
then the measurements in docs/operations/speed-measurement.md"
