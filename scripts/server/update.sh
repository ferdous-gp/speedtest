#!/usr/bin/env bash
# Moves the running site to the release named in Parameter Store.
#
#   sudo /opt/speedtest/update.sh
#
# Each release brings its own scripts and container settings, inside its nginx image.
# Before anything changes, the images are downloaded, those files are copied out, and
# the running versions are written down. If the release has another update.sh, that one
# takes over. If the release is not healthy, the previous one is started again with its
# own settings, and this script exits with an error.
#
# An update that is cut off, by a power failure for example, leaves the file
# update-in-progress. It names the last good release, and the next run uses that one to
# go back to, whatever the containers are at that moment.
#
# Exit codes, which scripts/deploy.sh explains to the person:
#   0 updated
#   1 not updated, the site is as it was
#   2 the site is down
#   3 the new release is running, but this could not be written down
#   4 a release's own update.sh stopped half-way, so the state is not known
set -euo pipefail

SPEEDTEST_HOME="${SPEEDTEST_HOME:-/opt/speedtest}"
SETTINGS_FILE="${SETTINGS_FILE:-/etc/speedtest/server.env}"
STATE_DIR="${STATE_DIR:-/var/lib/speedtest}"
COMPOSE_PROJECT="${COMPOSE_PROJECT:-speedtest}"
# Normally empty: the release's compose.aws.yaml sends the logs to CloudWatch. "none"
# keeps them on the server, to find out why a first start fails. See the deploy guide.
LOGS_FILE="${LOGS_FILE:-}"
ATTEMPTS="${ATTEMPTS:-5}"
RETRY_SECONDS="${RETRY_SECONDS:-5}"
HEALTH_SECONDS="${HEALTH_SECONDS:-120}"

readonly CURRENT="${STATE_DIR}/current-release"
readonly PREVIOUS="${STATE_DIR}/previous-release"
readonly IN_PROGRESS="${STATE_DIR}/update-in-progress"
readonly LOCK="${STATE_DIR}/update.lock"
readonly IMAGE_PATTERN='^[a-z0-9.:/_-]+@sha256:[0-9a-f]{64}$'
readonly FILES_IN_IMAGE=/opt/speedtest-server
# What is needed to start a release, and everything this release must bring.
readonly START_FILES=(compose.server.yaml compose.aws.yaml update.sh)
readonly ALL_FILES=("${START_FILES[@]}" startup.sh certificate.sh renew-certificate.sh)

WORK=""
FILES_CONTAINER=""
# Set only when an earlier update.sh handed over to this one. See hand_over_if_changed.
HANDED_OVER="${UPDATE_WORK_FOLDER:-}"
unset UPDATE_WORK_FOLDER

say() {
  printf '{"timestamp":"%s","severity":"%s","service":"update","message":"%s"}\n' \
    "$(date -u +%Y-%m-%dT%H:%M:%S+00:00)" "$1" "$2"
}

die() {
  say error "$1" >&2
  exit "${2:-1}"
}

retry() {
  local what="$1" attempt
  shift
  for attempt in $(seq "${ATTEMPTS}"); do
    if "$@"; then return 0; fi
    say warn "${what} failed, attempt ${attempt} of ${ATTEMPTS}" >&2
    [ "${attempt}" -eq "${ATTEMPTS}" ] || sleep "${RETRY_SECONDS}"
  done
  return 1
}

# value <name> <release record>
value() {
  printf '%s\n' "$2" | sed -n "s/^$1=//p"
}

check_release() {
  local release="$1" name
  [ "$(printf '%s\n' "${release}" | wc -l | tr -d ' ')" -eq 3 ] || return 1
  [[ "$(value RELEASE_ID "${release}")" =~ ^[0-9A-Za-z._-]{1,64}$ ]] || return 1
  for name in NGINX_IMAGE LIBRESPEED_IMAGE; do
    [[ "$(value "${name}" "${release}")" =~ ${IMAGE_PATTERN} ]] || return 1
    case "$(value "${name}" "${release}")" in
      "${REGISTRY}"/*) ;;
      *) return 1 ;;
    esac
  done
}

read_wanted_release() {
  aws ssm get-parameter --region "${AWS_REGION}" --name "${RELEASE_PARAMETER}" \
    --query Parameter.Value --output text
}

# The sign-in lasts 12 hours at AWS, so it is kept only while this script runs.
sign_in() {
  local password
  password="$(aws ecr get-login-password --region "${AWS_REGION}")" || return 1
  printf '%s' "${password}" |
    docker login --username AWS --password-stdin "${REGISTRY}" >/dev/null 2>&1
}

# take_files <release record> <folder>: copies the server's files out of the nginx
# image. The container is only created, never started, so nothing in the image runs.
take_files() {
  local result=0
  mkdir -p "$2" || return 1
  FILES_CONTAINER="$(docker create --pull never --network none "$(value NGINX_IMAGE "$1")")" || return 1
  docker cp --quiet "${FILES_CONTAINER}:${FILES_IN_IMAGE}/." "$2" || result=1
  remove_files_container
  return "${result}"
}

remove_files_container() {
  [ -n "${FILES_CONTAINER}" ] || return 0
  docker rm --force "${FILES_CONTAINER}" >/dev/null || say warn "could not remove ${FILES_CONTAINER}" >&2
  FILES_CONTAINER=""
}

# has_files <folder> <name...>: every named file is there and not empty.
has_files() {
  local folder="$1" name
  shift
  for name in "$@"; do
    if [ ! -f "${folder}/${name}" ] || [ ! -s "${folder}/${name}" ]; then
      say error "${name} is missing or empty in the release" >&2
      return 1
    fi
  done
}

# A file is written beside the old one and then renamed, never written over it, because
# bash may still be reading it. write_files is the half that can fail, on a full disk
# for example, so it runs before the containers are touched.
write_files() {
  local file mode
  for file in "$1"/*; do
    case "${file}" in *.sh) mode=0755 ;; *) mode=0644 ;; esac
    install -m "${mode}" "${file}" "${SPEEDTEST_HOME}/.new.${file##*/}" || return 1
  done
}

put_in_place() {
  local file name
  for file in "$1"/*; do
    name="${file##*/}"
    mv -f "${SPEEDTEST_HOME}/.new.${name}" "${SPEEDTEST_HOME}/${name}" || return 1
  done
}

same_content() {
  [ "$(sha256sum <"$1")" = "$(sha256sum <"$2")" ]
}

# Lets the release's own update.sh do the rest, if it is another one. It starts from
# the beginning with the lock and the working folder of this process. This process waits
# and cleans up, so nothing stays behind if the other script fails at its first line.
# Older scripts rely on the name UPDATE_WORK_FOLDER and on the lock being file number 9,
# so do not change them.
hand_over_if_changed() {
  local script="${WORK}/wanted/update.sh"
  if same_content "${script}" "${BASH_SOURCE[0]}"; then return 0; fi
  [ -z "${HANDED_OVER}" ] ||
    die "the release record changed during the update; nothing was changed. Run the update again"
  bash -n "${script}" || die "the release's update.sh has a syntax error; nothing was changed"
  mv "${WORK}/wanted" "${WORK}/handed-over" || die "could not prepare the hand-over; nothing was changed"
  say info "handing over to the update.sh of the wanted release"
  local result=0
  UPDATE_WORK_FOLDER="${WORK}" bash "${WORK}/handed-over/update.sh" || result=$?
  case "${result}" in
    0)
      # A script that was cut off can end without an error and without doing anything.
      [ -f "${CURRENT}" ] && [ ! -e "${IN_PROGRESS}" ] &&
        [ "$(images_of "$(cat "${CURRENT}")")" = "$(images_of "$1")" ] ||
        die "the release's update.sh ended without finishing the update" 4
      ;;
    1 | 2 | 3) ;;
    *) die "the release's update.sh stopped unexpectedly with ${result}" 4 ;;
  esac
  exit "${result}"
}

# compose <folder with the release's files> <arguments...>
compose() {
  local folder="$1" settings
  shift
  settings=(--file "${folder}/compose.server.yaml")
  [ "${LOGS_FILE}" = none ] || settings+=(--file "${LOGS_FILE:-${folder}/compose.aws.yaml}")
  docker compose --project-name "${COMPOSE_PROJECT}" "${settings[@]}" "$@"
}

# start_release <release record> <folder with its files>: starts it and waits until
# both containers are healthy.
start_release() {
  NGINX_IMAGE="$(value NGINX_IMAGE "$1")" \
    LIBRESPEED_IMAGE="$(value LIBRESPEED_IMAGE "$1")" \
    compose "$2" up --detach --pull never --remove-orphans \
    --wait --wait-timeout "${HEALTH_SECONDS}" >&2
}

# "docker ps" leaves out the digest, so the container itself is asked.
running_image() {
  local id
  id="$(docker ps --all --quiet --filter "label=com.docker.compose.project=${COMPOSE_PROJECT}" \
    --filter "label=com.docker.compose.service=$1")"
  [ -z "${id}" ] || docker inspect --format '{{.Config.Image}}' "${id%%$'\n'*}"
}

# The release to go back to: what is really running, not what the last release file says.
# After an update that was cut off, it is the good release that was written down then.
read_running_release() {
  local nginx librespeed id=unknown
  if [ -f "${IN_PROGRESS}" ]; then
    cat "${IN_PROGRESS}"
    return
  fi
  nginx="$(running_image nginx)"
  librespeed="$(running_image librespeed)"
  if [ -z "${nginx}" ] || [ -z "${librespeed}" ]; then
    # A container is missing. The record still names the last good release.
    [ ! -f "${CURRENT}" ] || cat "${CURRENT}"
    return
  fi
  if [ -f "${CURRENT}" ] &&
    grep -qxF "NGINX_IMAGE=${nginx}" "${CURRENT}" &&
    grep -qxF "LIBRESPEED_IMAGE=${librespeed}" "${CURRENT}"; then
    id="$(value RELEASE_ID "$(cat "${CURRENT}")")"
  fi
  printf 'RELEASE_ID=%s\nNGINX_IMAGE=%s\nLIBRESPEED_IMAGE=%s' "${id}" "${nginx}" "${librespeed}"
}

# save <release record> <file>: replaced in one step, so it is never half-written, and
# really on the disk before anything else happens.
save() {
  printf '%s\n' "$1" >"$2.new" && sync "$2.new" && mv -f "$2.new" "$2" && sync "${STATE_DIR}"
}

images_of() {
  value NGINX_IMAGE "$1"
  value LIBRESPEED_IMAGE "$1"
}

# The disk is small. Keeps the images of this release and the previous one.
remove_old_images() {
  local keep image
  keep="$(images_of "$1")"
  [ ! -f "${PREVIOUS}" ] || keep="${keep}
$(images_of "$(cat "${PREVIOUS}")")"
  docker image ls --digests --format '{{.Repository}}@{{.Digest}}' |
    { grep -E "^${REGISTRY}/.*@sha256:" || true; } | sort -u |
    while read -r image; do
      if grep -qxF "${image}" <<<"${keep}"; then continue; fi
      docker image rm "${image}" >/dev/null 2>&1 || say warn "could not remove ${image}"
    done
}

# Starts the previous release with its own settings, and puts its own files back.
go_back() {
  local previous="$1" files="${WORK}/running"
  if [ -z "${previous}" ]; then
    die "the release is not healthy and there is no earlier one to go back to" 2
  fi
  say warn "the new release is not healthy, going back to $(value RELEASE_ID "${previous}")"
  if ! start_release "${previous}" "${files}"; then
    die "the previous release is not healthy either; the site is down" 2
  fi
  if ! save "${previous}" "${CURRENT}" || ! rm -f "${IN_PROGRESS}"; then
    say warn "could not write down that $(value RELEASE_ID "${previous}") is running"
  fi
  if ! write_files "${files}" || ! put_in_place "${files}"; then
    die "went back to the previous release, but could not put its files back in ${SPEEDTEST_HOME}"
  fi
  die "went back to the previous release; the release record now names a release that is not running"
}

# WORK holds the registry sign-in and the releases' files, only while this runs.
cleanup() {
  remove_files_container
  rm -rf "${WORK}" "${SPEEDTEST_HOME}"/.new.*
}

# The lock belongs to the open file number 9, not to the file's existence. Linux
# releases it when the last process that has it open ends, also after a power failure.
take_lock() {
  if [ -n "${HANDED_OVER}" ]; then
    if [ ! -f "${HANDED_OVER}/handed-over/update.sh" ] || [ ! "/proc/$$/fd/9" -ef "${LOCK}" ] ||
      ! flock --nonblock 9; then
      die "UPDATE_WORK_FOLDER is only for one update.sh handing over to another. Unset it"
    fi
    trap cleanup EXIT
    WORK="${HANDED_OVER}"
  else
    mkdir -p "${STATE_DIR}"
    exec 9>>"${LOCK}"
    flock --nonblock 9 || die "another update is running; nothing was changed"
    trap cleanup EXIT
    WORK="$(mktemp -d)"
  fi
  export DOCKER_CONFIG="${WORK}/docker-config"
  mkdir -p "${DOCKER_CONFIG}"
}

read_settings() {
  local name
  [ -r "${SETTINGS_FILE}" ] || die "missing ${SETTINGS_FILE}"
  set -a
  # shellcheck source=/dev/null
  . "${SETTINGS_FILE}"
  set +a
  for name in AWS_REGION REGISTRY RELEASE_PARAMETER ENVIRONMENT PUBLIC_ADDRESS; do
    [ -n "${!name:-}" ] || die "${name} is not set in ${SETTINGS_FILE}"
  done
}

main() {
  local name wanted running
  take_lock
  read_settings

  wanted="$(retry "reading the release record" read_wanted_release)" ||
    die "could not read the release record ${RELEASE_PARAMETER}"
  check_release "${wanted}" || die "the release record is not valid; nothing was changed"
  say info "wanted release is $(value RELEASE_ID "${wanted}")"

  retry "signing in to the image registry" sign_in ||
    die "could not sign in to the image registry; nothing was changed"
  for name in NGINX_IMAGE LIBRESPEED_IMAGE; do
    retry "downloading $(value "${name}" "${wanted}")" \
      docker pull --quiet "$(value "${name}" "${wanted}")" >/dev/null ||
      die "could not download $(value "${name}" "${wanted}"); nothing was changed"
  done

  if ! take_files "${wanted}" "${WORK}/wanted" || ! has_files "${WORK}/wanted" update.sh; then
    die "the wanted release does not bring its own files; nothing was changed"
  fi
  hand_over_if_changed "${wanted}"
  # Only now, because the list of files belongs to the release's own update.sh.
  has_files "${WORK}/wanted" "${ALL_FILES[@]}" ||
    die "the wanted release does not bring all its files; nothing was changed"

  running="$(read_running_release)"
  [ ! -f "${IN_PROGRESS}" ] ||
    say warn "an earlier update was cut off; the last good release is $(value RELEASE_ID "${running:-RELEASE_ID=none}")"
  if [ -n "${running}" ]; then
    for name in NGINX_IMAGE LIBRESPEED_IMAGE; do
      docker image inspect "$(value "${name}" "${running}")" >/dev/null 2>&1 ||
        retry "downloading $(value "${name}" "${running}")" \
          docker pull --quiet "$(value "${name}" "${running}")" >/dev/null ||
        die "the running release's images are not here, so going back would not work; nothing was changed"
    done
    if ! take_files "${running}" "${WORK}/running" || ! has_files "${WORK}/running" "${START_FILES[@]}"; then
      die "the settings of the running release cannot be read, so going back would not work; nothing was changed"
    fi
  fi
  write_files "${WORK}/wanted" || die "could not write to ${SPEEDTEST_HOME}; nothing was changed"
  if [ -n "${running}" ] && [ "$(images_of "${running}")" != "$(images_of "${wanted}")" ]; then
    save "${running}" "${PREVIOUS}" || die "could not write to ${STATE_DIR}; nothing was changed"
  fi
  save "${running}" "${IN_PROGRESS}" || die "could not write to ${STATE_DIR}; nothing was changed"

  if ! start_release "${wanted}" "${WORK}/wanted" || ! put_in_place "${WORK}/wanted"; then
    go_back "${running}"
  fi
  if ! save "${wanted}" "${CURRENT}" || ! rm -f "${IN_PROGRESS}"; then
    die "release $(value RELEASE_ID "${wanted}") is running and healthy, but this could not be written to ${STATE_DIR}" 3
  fi
  remove_old_images "${wanted}" || say warn "could not remove old images"
  say info "release $(value RELEASE_ID "${wanted}") is running and healthy"
  [ "${LOGS_FILE}" != none ] ||
    say warn "no logs go to CloudWatch, so its log alarms do not work. Run update.sh without LOGS_FILE to change that"
}

main "$@"
