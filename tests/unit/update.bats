#!/usr/bin/env bats
# scripts/server/update.sh with stand-ins for aws and docker.
# Variables inside a stand-in are its own, so single quotes are meant.
# shellcheck disable=SC2016
bats_require_minimum_version 1.5.0

REGISTRY=123456789012.dkr.ecr.us-east-1.amazonaws.com
A=$(printf 'a%.0s' {1..64})
B=$(printf 'b%.0s' {1..64})
C=$(printf 'c%.0s' {1..64})

release() { # release <id> <nginx digest> [LibreSpeed digest]
  printf 'RELEASE_ID=%s\nNGINX_IMAGE=%s/speedtest/nginx@sha256:%s\nLIBRESPEED_IMAGE=%s/speedtest/librespeed@sha256:%s\n' \
    "$1" "${REGISTRY}" "$2" "${REGISTRY}" "${3:-$2}"
}

# The server's files inside the nginx image with this digest: the project's own
# files, with one container setting that is different in each release.
files_in_image() { # files_in_image <digest>
  local folder="${WORLD}/files/$1"
  mkdir -p "${folder}"
  cp /project/docker/compose.server.yaml /project/docker/compose.aws.yaml \
    /project/scripts/server/*.sh "${folder}/"
  echo "# settings of ${1:0:1}" >>"${folder}/compose.server.yaml"
}

# Gives a release its own update.sh, which says so when it runs.
own_update_script() { # own_update_script <digest>
  sed -i "s/^main \"\\\$@\"\$/echo 'script of ${1:0:1}' >>\"\${CALLS}\"\n&/" "${WORLD}/files/$1/update.sh"
  grep -q "script of ${1:0:1}" "${WORLD}/files/$1/update.sh"
}

setup() {
  load stand-ins
  refuse_outside_commands
  export WORLD="${BATS_TEST_TMPDIR}/world"
  export STATE_DIR="${BATS_TEST_TMPDIR}/state"
  export SETTINGS_FILE="${BATS_TEST_TMPDIR}/server.env"
  export SPEEDTEST_HOME="${BATS_TEST_TMPDIR}/home"
  export ATTEMPTS=3 RETRY_SECONDS=0 UNHEALTHY=none BROKEN_PULL=none BROKEN_COPY=none
  mkdir -p "${WORLD}" "${STATE_DIR}" "${BATS_TEST_TMPDIR}/tmp"
  printf '%s\n' AWS_REGION=us-east-1 ENVIRONMENT=aws "REGISTRY=${REGISTRY}" \
    RELEASE_PARAMETER=/speedtest/release PUBLIC_ADDRESS=203.0.113.10 >"${SETTINGS_FILE}"
  files_in_image "${A}"
  files_in_image "${B}"
  files_in_image "${C}"
  # What the startup data puts on a new server.
  cp -R "${WORLD}/files/${A}" "${SPEEDTEST_HOME}"

  stand_in aws '
    case "$1 $2" in
      "ssm get-parameter") cat "${WORLD}/wanted" ;;
      "ecr get-login-password") echo fake-password ;;
      *) echo "unexpected call" >&2; exit 97 ;;
    esac'
  # $WORLD/running holds the images of the running release.
  stand_in docker '
    digest() { printf "%s" "${1##*:}"; }
    case "$1" in
      login) [ "$(cat)" = fake-password ] && echo sign-in >"${DOCKER_CONFIG}/config.json" ;;
      pull) [ "$(digest "$3")" != "${BROKEN_PULL}" ] ;;
      create) echo "files-$(digest "${!#}")"; touch "${WORLD}/created-container" ;;
      cp)
        from="${3#files-}"
        [ "${from#*:}" = /opt/speedtest-server/. ] || { echo "unexpected path" >&2; exit 97; }
        from="${from%%:*}"
        [ "${from}" != "${BROKEN_COPY}" ] && cp -R "${WORLD}/files/${from}/." "$4" ;;
      rm) rm "${WORLD}/created-container" ;;
      ps)
        [ -f "${WORLD}/running" ] || exit 0
        [[ "$*" == *--quiet* ]] || { echo "docker ps hides the digest" >&2; exit 97; }
        for name in nginx librespeed; do
          case "$*" in *service=${name}*) ! grep -q "/${name}@" "${WORLD}/running" || echo "${name}" ;; esac
        done ;;
      inspect) grep "/$4@" "${WORLD}/running" ;;
      compose)
        printf "%s\n%s\n" "${NGINX_IMAGE}" "${LIBRESPEED_IMAGE}" >"${WORLD}/running"
        [ "$4 $6" = "--file up" ] || { [ "$4 $6" = "--file --file" ] && [ -s "$7" ]; } || exit 97
        tail -n 1 "$5" >>"${WORLD}/settings-used"
        cp "${STATE_DIR}/previous-release" "${WORLD}/previous-at-start" 2>/dev/null
        rm -rf "${WORLD}/home-at-start"
        cp -R "${SPEEDTEST_HOME}" "${WORLD}/home-at-start"
        [ "${UNHEALTHY}" != all ] && [ "$(digest "${NGINX_IMAGE}")" != "${UNHEALTHY}" ] ;;
      image) [ "$2" != ls ] || [ ! -e "${WORLD}/image-list-fails" ] || exit 1; [ "$2" = rm ] || cat "${WORLD}/images" 2>/dev/null; exit 0 ;;
      *) echo "unexpected call" >&2; exit 97 ;;
    esac'
}

# Runs the installed script, like deploy.sh does. Whatever happens, no working
# folder, registry sign-in, half-written file or temporary container may stay behind.
run_update() {
  TMPDIR="${BATS_TEST_TMPDIR}/tmp" run bash "${SPEEDTEST_HOME}/update.sh"
  [ -z "$(ls -A "${BATS_TEST_TMPDIR}/tmp")" ]
  [ -z "$(find "${SPEEDTEST_HOME}" -name '.new.*')" ]
  [ ! -e "${WORLD}/created-container" ]
}

runs() {
  grep -q "nginx@sha256:$1" "${WORLD}/running"
}

# installed <digest>: the server has exactly the files of that release.
installed() {
  diff -r "${SPEEDTEST_HOME}" "${WORLD}/files/$1"
}

# No update holds the lock, and none was cut off.
unlocked() {
  flock --nonblock "${STATE_DIR}/update.lock" true
  [ ! -e "${STATE_DIR}/update-in-progress" ]
}

settings_used() {
  tr '\n' ',' <"${WORLD}/settings-used"
}

# A server that already runs release "old" (digest a).
running_old_release() {
  release old "${A}" >"${WORLD}/wanted"
  run_update
  [ "${status}" -eq 0 ]
  : >"${CALLS}"
  rm "${WORLD}/settings-used"
}

# Release "old" still runs with its own files, and the next update is not blocked.
nothing_changed() {
  [ "${status}" -eq 1 ]
  not_called '^docker compose'
  runs "${A}"
  installed "${A}"
  diff "${STATE_DIR}/current-release" <(release old "${A}")
  [ ! -e "${STATE_DIR}/previous-release" ]
  unlocked
}

@test "a new server starts the release named in Parameter Store" {
  release new "${B}" >"${WORLD}/wanted"
  run_update
  [ "${status}" -eq 0 ]
  runs "${B}"
  diff "${STATE_DIR}/current-release" "${WORLD}/wanted"
  [ ! -e "${STATE_DIR}/previous-release" ]
  unlocked
}

@test "the running release is written down before anything changes" {
  running_old_release
  release new "${B}" >"${WORLD}/wanted"
  run_update
  [ "${status}" -eq 0 ]
  runs "${B}"
  diff "${WORLD}/previous-at-start" <(release old "${A}")
  diff "${STATE_DIR}/current-release" "${WORLD}/wanted"
}

@test "a release starts with its own settings, also when only those changed" {
  running_old_release
  release new "${B}" "${A}" >"${WORLD}/wanted"
  run_update
  [ "${status}" -eq 0 ]
  [ "$(settings_used)" = "# settings of b," ]
  called '--file [^ ]*/wanted/compose.server.yaml --file [^ ]*/wanted/compose.aws.yaml up'
  diff "${STATE_DIR}/previous-release" <(release old "${A}")
  # The scripts are replaced only after the new release is healthy.
  diff -r "${WORLD}/home-at-start" "${WORLD}/files/${A}" --exclude '.new.*'
  installed "${B}"
  [ "$(stat -c %a "${SPEEDTEST_HOME}/update.sh")" = 755 ]
  [ "$(stat -c %a "${SPEEDTEST_HOME}/compose.server.yaml")" = 644 ]
}

@test "the CloudWatch settings are left out only when asked, with a warning" {
  release new "${B}" >"${WORLD}/wanted"
  own_update_script "${B}"
  LOGS_FILE=none run_update
  [ "${status}" -eq 0 ]
  # It also counts after a hand-over.
  called 'script of b'
  not_called 'compose.aws.yaml'
  [[ "${output}" == *"no logs go to CloudWatch"* ]]
  run_update
  [ "${status}" -eq 0 ]
  called '--file [^ ]*/wanted/compose.aws.yaml up'
  [[ "${output}" != *"no logs go to CloudWatch"* ]]
}

@test "an installed script is replaced, never written over" {
  running_old_release
  # A second name for the same file keeps the old contents only if it was replaced.
  ln "${SPEEDTEST_HOME}/update.sh" "${WORLD}/open-script"
  own_update_script "${B}"
  release new "${B}" >"${WORLD}/wanted"
  run_update
  [ "${status}" -eq 0 ]
  installed "${B}"
  diff "${WORLD}/open-script" "${WORLD}/files/${A}/update.sh"
}

@test "a changed update script takes over once, before anything changes" {
  running_old_release
  own_update_script "${B}"
  release new "${B}" >"${WORLD}/wanted"
  run_update
  [ "${status}" -eq 0 ]
  [ "$(grep -c 'handing over' <<<"${output}")" -eq 1 ]
  [ "$(grep -E '^script of|^docker compose' "${CALLS}" | cut -d ' ' -f 1-3 | tr '\n' ',')" \
    = "script of b,docker compose --project-name," ]
  runs "${B}"
  installed "${B}"
  unlocked
  # Going back to the older release works in the same way.
  release old "${A}" >"${WORLD}/wanted"
  run_update
  [ "${status}" -eq 0 ]
  runs "${A}"
  installed "${A}"
  [ "$(settings_used)" = "# settings of b,# settings of a," ]
}

@test "a release record that changes during the update cannot cause a loop" {
  running_old_release
  own_update_script "${B}"
  own_update_script "${C}"
  release new "${B}" >"${WORLD}/wanted"
  release newer "${C}" >"${WORLD}/wanted-later"
  stand_in aws '
    case "$1 $2" in
      "ssm get-parameter") cat "${WORLD}/wanted"; cp "${WORLD}/wanted-later" "${WORLD}/wanted" ;;
      *) echo fake-password ;;
    esac'
  run_update
  [[ "${output}" == *"record changed during the update"* ]]
  [ "$(count_calls '^script of')" -eq 1 ]
  nothing_changed
}

@test "an update script that cannot work changes nothing" {
  running_old_release
  release new "${B}" >"${WORLD}/wanted"
  echo 'if then' >>"${WORLD}/files/${B}/update.sh"
  run_update
  [[ "${output}" == *"syntax error"* ]]
  nothing_changed
  # One that needs a setting this server does not have, so it stops after taking over.
  files_in_image "${B}"
  sed -i 's/ENVIRONMENT PUBLIC_ADDRESS/& NEW_SETTING/' "${WORLD}/files/${B}/update.sh"
  run_update
  [[ "${output}" == *"handing over"*"NEW_SETTING is not set"* ]]
  nothing_changed
}

@test "an unhealthy release is replaced by the previous one, and that is an error" {
  running_old_release
  own_update_script "${B}"
  release new "${B}" >"${WORLD}/wanted"
  UNHEALTHY="${B}" run_update
  [ "${status}" -eq 1 ]
  [[ "${output}" == *"went back to the previous release"* ]]
  runs "${A}"
  diff "${STATE_DIR}/current-release" <(release old "${A}")
  # The new release was tried with its settings, then the old ones came back.
  [ "$(settings_used)" = "# settings of b,# settings of a," ]
  installed "${A}"
  unlocked
}

@test "going back uses the previous release's own files, not what is in the folder" {
  running_old_release
  echo '# changed by hand' >>"${SPEEDTEST_HOME}/compose.server.yaml"
  release new "${B}" >"${WORLD}/wanted"
  UNHEALTHY="${B}" run_update
  [ "${status}" -eq 1 ]
  [ "$(settings_used)" = "# settings of b,# settings of a," ]
  installed "${A}"
}

@test "an unhealthy first release has nothing to go back to" {
  release new "${B}" >"${WORLD}/wanted"
  UNHEALTHY="${B}" run_update
  [ "${status}" -eq 2 ]
  [[ "${output}" == *"no earlier one"* ]]
  [ ! -e "${STATE_DIR}/current-release" ]
}

@test "a failed download changes nothing" {
  running_old_release
  release new "${B}" >"${WORLD}/wanted"
  BROKEN_PULL="${B}" run_update
  nothing_changed
}

@test "a release with missing files changes nothing" {
  running_old_release
  release new "${B}" >"${WORLD}/wanted"
  local name
  for name in $(cd "${WORLD}/files/${A}" && ls); do
    files_in_image "${B}"
    rm "${WORLD}/files/${B}/${name}"
    run_update
    [[ "${output}" == *"${name} is missing or empty"* ]]
    nothing_changed
    : >"${WORLD}/files/${B}/${name}"
    run_update
    [[ "${output}" == *"${name} is missing or empty"* ]]
    nothing_changed
  done
  files_in_image "${B}"
  BROKEN_COPY="${B}" run_update
  [[ "${output}" == *"does not bring its own files"* ]]
  nothing_changed
}

@test "nothing changes if the running release's settings cannot be read" {
  running_old_release
  release new "${B}" >"${WORLD}/wanted"
  BROKEN_COPY="${A}" run_update
  [[ "${output}" == *"going back would not work"* ]]
  nothing_changed
}

@test "a bad release record is refused" {
  running_old_release
  local bad
  for bad in \
    "$(release new "${B}" | sed 's/@sha256.*/:latest/')" \
    "$(release new "${B}" | sed "s/${REGISTRY}/example.com/")" \
    "$(release 'new; reboot' "${B}")" \
    "$(release new "${B}")"$'\nEXTRA=1' \
    "None"; do
    printf '%s\n' "${bad}" >"${WORLD}/wanted"
    run_update
    [ "${status}" -eq 1 ]
    [[ "${output}" == *"release record is not valid"* ]]
  done
  not_called '^docker (pull|create|compose)'
}

@test "attempts are limited" {
  stand_in aws 'exit 1'
  run_update
  [ "${status}" -eq 1 ]
  [ "$(count_calls '^aws ssm')" -eq 3 ]
  not_called '^docker'
}

@test "old images are removed, the current and previous ones are kept" {
  running_old_release
  release new "${B}" >"${WORLD}/wanted"
  printf '%s\n' "${REGISTRY}/speedtest/nginx@sha256:${A}" "${REGISTRY}/speedtest/nginx@sha256:${B}" \
    "${REGISTRY}/speedtest/nginx@sha256:${C}" "other/image@sha256:${C}" >"${WORLD}/images"
  run_update
  [ "${status}" -eq 0 ]
  [ "$(count_calls '^docker image rm')" -eq 1 ]
  called "^docker image rm ${REGISTRY}/speedtest/nginx@sha256:${C}"
}

@test "two updates cannot run at the same time" {
  release new "${B}" >"${WORLD}/wanted"
  exec 8>"${STATE_DIR}/update.lock"
  flock 8
  run_update
  [ "${status}" -eq 1 ]
  [[ "${output}" == *"another update is running"* ]]
  exec 8>&-
  # Pretending to be a hand-over does not work either, and removes nothing.
  mkdir "${WORLD}/handed-over"
  touch "${WORLD}/handed-over/update.sh"
  UPDATE_WORK_FOLDER="${WORLD}" run_update
  [ "${status}" -eq 1 ]
  [ -d "${WORLD}/handed-over" ]
  not_called .
}

@test "a lock file that is left after a power failure does not block" {
  running_old_release
  [ -e "${STATE_DIR}/update.lock" ]
  release new "${B}" >"${WORLD}/wanted"
  run_update
  [ "${status}" -eq 0 ]
  runs "${B}"
}

# The power fails while release "new" (digest b) is being tried.
cut_off_update() {
  running_old_release
  release new "${B}" >"${WORLD}/wanted"
  release old "${A}" >"${STATE_DIR}/update-in-progress"
  grep _IMAGE= "${WORLD}/wanted" | cut -d = -f 2 >"${WORLD}/running"
}

@test "after a cut-off update, the good release is used to go back to" {
  cut_off_update
  UNHEALTHY="${B}" run_update
  [ "${status}" -eq 1 ]
  [[ "${output}" == *"was cut off; the last good release is old"* ]]
  runs "${A}"
  installed "${A}"
  diff "${STATE_DIR}/current-release" <(release old "${A}")
  unlocked
}

@test "after a cut-off update, a healthy release completes it" {
  cut_off_update
  run_update
  [ "${status}" -eq 0 ]
  runs "${B}"
  installed "${B}"
  diff "${STATE_DIR}/previous-release" <(release old "${A}")
  unlocked
}

@test "if a container is missing, the recorded release is used to go back to" {
  running_old_release
  sed -i /librespeed/d "${WORLD}/running"
  release new "${B}" >"${WORLD}/wanted"
  UNHEALTHY="${B}" run_update
  [ "${status}" -eq 1 ]
  runs "${A}"
}

@test "if the previous release is not healthy either, the site is reported as down" {
  running_old_release
  own_update_script "${B}"
  release new "${B}" >"${WORLD}/wanted"
  UNHEALTHY=all run_update
  [ "${status}" -eq 2 ]
  [[ "${output}" == *"the site is down"* ]]
  # The next update still knows the last good release.
  diff "${STATE_DIR}/update-in-progress" <(release old "${A}")
  UNHEALTHY="${B}" run_update
  [ "${status}" -eq 1 ]
  runs "${A}"
  unlocked
}

@test "an update script that fails at its first line leaves nothing behind" {
  running_old_release
  release new "${B}" >"${WORLD}/wanted"
  sed -i '2i false_command_that_does_not_exist || exit 1' "${WORLD}/files/${B}/update.sh"
  run_update
  nothing_changed
  # Cut off, so it only defines things and ends without an error.
  files_in_image "${B}"
  sed -i '/^main "/d' "${WORLD}/files/${B}/update.sh"
  run_update
  [ "${status}" -eq 4 ]
  [[ "${output}" == *"without finishing"* ]]
  not_called '^docker compose'
  unlocked
}

@test "a healthy release that cannot be written down is not called a failed update" {
  running_old_release
  mkdir "${STATE_DIR}/current-release.new"
  release new "${B}" >"${WORLD}/wanted"
  run_update
  [ "${status}" -eq 3 ]
  [[ "${output}" == *"is running and healthy, but"* ]]
  runs "${B}"
}

@test "failing to list old images is only a warning" {
  running_old_release
  touch "${WORLD}/image-list-fails"
  release new "${B}" >"${WORLD}/wanted"
  run_update
  [ "${status}" -eq 0 ]
  [[ "${output}" == *"could not remove old images"* ]]
}
