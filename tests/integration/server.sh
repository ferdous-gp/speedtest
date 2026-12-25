#!/usr/bin/env bash
# The server's own scripts, run for real in an Amazon Linux 2023 container:
# package install, certificate, first start, update, return, a failed update and a
# certificate renewal. Images go through a throwaway registry on this computer.
#
# Each test release brings its own memory limit for nginx, which is read from the
# running container: 256 MB in the project's file, 200 in "second", 128 in "broken".
#
# Stand-ins replace the metadata address, systemd, Parameter Store and the ECR
# sign-in. Those four are proven only on AWS.
set -euo pipefail
# shellcheck source=tests/integration/lib.sh
. "$(dirname "$0")/lib.sh"

readonly REGISTRY_PORT="${CHECK_REGISTRY_PORT:-15000}"
readonly REGISTRY="127.0.0.1:${REGISTRY_PORT}"
readonly SERVER="${TEST_PROJECT}-server"
readonly REGISTRY_CONTAINER="${TEST_PROJECT}-registry"
readonly UPDATE_PROJECT=speedtest-update
readonly FOLDER="${WORK_DIR}/server-test"
readonly STAND_INS="${PROJECT_ROOT}/tests/integration/server-stand-ins"

our_images() {
  docker image ls --digests --format '{{.Repository}}@{{.Digest}}' | grep "^${REGISTRY}/" || true
}

cleanup() {
  local leftovers
  docker rm --force --volumes "${SERVER}" "${REGISTRY_CONTAINER}" >/dev/null 2>&1 || true
  leftovers="$(docker ps --all --quiet --filter "label=com.docker.compose.project=${UPDATE_PROJECT}")"
  # Only containers of this test's own Compose project.
  # shellcheck disable=SC2086
  [ -z "${leftovers}" ] || docker rm --force --volumes ${leftovers} >/dev/null
  docker network rm "${UPDATE_PROJECT}_app" >/dev/null 2>&1 || true
  our_images | while read -r image; do docker image rm "${image}" >/dev/null 2>&1 || true; done
  docker image ls --format '{{.Repository}}:{{.Tag}}' | { grep "^${REGISTRY}/" || true; } |
    while read -r image; do docker image rm "${image}" >/dev/null 2>&1 || true; done
  rm -rf "${FOLDER}"
}
trap cleanup EXIT
cleanup
mkdir -p "${FOLDER}/tls" "${FOLDER}/home"

on_server() {
  docker exec "${SERVER}" "$@"
}

# push <image> <name> <tag>: prints the address with its digest.
push() {
  local target="${REGISTRY}/speedtest/$2"
  docker tag "$1" "${target}:$3"
  docker push --quiet "${target}:$3" >/dev/null || fail "could not push ${target}:$3"
  docker image inspect --format '{{range .RepoDigests}}{{println .}}{{end}}' "${target}:$3" |
    grep "^${target}@" | head -n 1
}

want_release() {
  printf 'RELEASE_ID=%s\nNGINX_IMAGE=%s\nLIBRESPEED_IMAGE=%s\n' "$1" "$2" "$3" >"${FOLDER}/release"
}

# nginx_container <what to show>: asks Docker about the running nginx container.
nginx_container() {
  docker inspect --format "$1" "$(docker ps --quiet \
    --filter "label=com.docker.compose.project=${UPDATE_PROJECT}" \
    --filter "label=com.docker.compose.service=nginx")"
}

running_nginx() {
  nginx_container '{{.Config.Image}}'
}

memory_limit() {
  echo "$(($(nginx_container '{{.HostConfig.Memory}}') / 1048576)) MB"
}

# changed_release <tag> <memory limit> [more Dockerfile lines]: the project's nginx
# image, in which only the server's own files are different.
changed_release() {
  docker build --quiet --tag "${REGISTRY}/speedtest/nginx:$1" - >/dev/null <<EOF
FROM ${NGINX_IMAGE}
RUN cd /opt/speedtest-server \
  && sed -i 's/mem_limit: 256m/mem_limit: $2/' compose.server.yaml && grep -q 'mem_limit: $2' compose.server.yaml \
  && echo '# release $1' >>update.sh
${3:-}
EOF
}

files_in_image() {
  docker run --rm --network none --workdir /opt/speedtest-server --entrypoint sh "$1" -c 'sha256sum *'
}

files_on_server() {
  on_server sh -c "cd '${FOLDER}/home' && sha256sum *"
}

# Containers that update.sh made to copy files from, a held lock, or a working folder.
left_behind() {
  docker ps --all --filter status=created --format '{{.Image}}' | grep "^${REGISTRY}/" || true
  on_server sh -c 'ls -d /var/lib/speedtest/update-in-progress /tmp/tmp.* 2>/dev/null; flock -n /var/lib/speedtest/update.lock true || echo locked'
  find "${FOLDER}/home" -name '.new.*'
}

# update: runs the installed update script and shows its messages.
update() {
  on_server bash "${FOLDER}/home/update.sh" 2>&1
}

site_status() {
  curl --insecure --silent --output /dev/null --write-out '%{http_code}' --max-time 10 \
    "https://127.0.0.1:${HTTPS_PORT}/backend/empty.php" || true
}

fingerprint() {
  on_server openssl x509 -in "${FOLDER}/tls/server.crt" -noout -fingerprint -sha256
}

log "Building the images"
site build librespeed nginx >/dev/null 2>&1 || fail "could not build the images"
docker run --detach --name "${REGISTRY_CONTAINER}" \
  --publish "127.0.0.1:${REGISTRY_PORT}:5000" "${REGISTRY_IMAGE}" >/dev/null
for _ in 1 2 3 4 5 6 7 8 9 10; do
  curl --silent --fail --output /dev/null "http://${REGISTRY}/v2/" && break
  sleep 1
done
changed_release second 200m
changed_release broken 128m 'HEALTHCHECK --interval=1s --retries=2 CMD false'
changed_release incomplete 64m 'RUN rm /opt/speedtest-server/compose.aws.yaml'
librespeed="$(push "${LIBRESPEED_IMAGE}" librespeed first)"
first="$(push "${NGINX_IMAGE}" nginx first)"
second="$(push "${REGISTRY}/speedtest/nginx:second" nginx second)"
broken="$(push "${REGISTRY}/speedtest/nginx:broken" nginx broken)"
incomplete="$(push "${REGISTRY}/speedtest/nginx:incomplete" nginx incomplete)"
[ -n "${second}" ] && [ -n "${broken}" ] && [ -n "${incomplete}" ] || fail "a test image was not pushed"
[ "${first}" != "${second}" ] || fail "changed server files did not change the image's digest"
pass "changing only the server's files gives the image a new digest"

# The same files, in the same layout, that the startup data puts on the server.
cp "${PROJECT_ROOT}"/scripts/server/*.sh "${PROJECT_ROOT}"/docker/compose.{server,aws}.yaml "${FOLDER}/home/"
chmod 0755 "${FOLDER}"/home/*.sh
cat >"${FOLDER}/server.env" <<EOF
AWS_REGION=us-east-1
ENVIRONMENT=local
REGISTRY=${REGISTRY}
RELEASE_PARAMETER=/speedtest/release
LOG_GROUP=/speedtest/site
PUBLIC_ADDRESS=127.0.0.1
SERVER_OS_RELEASE=${SERVER_OS_RELEASE}
SERVER_DOCKER_PACKAGE=${SERVER_DOCKER_PACKAGE}
SERVER_COMPOSE_VERSION=${SERVER_COMPOSE_VERSION}
SERVER_COMPOSE_SHA256=${SERVER_COMPOSE_SHA256}
EOF
# The project folder has the same path inside, because Docker itself resolves the
# certificate folder's path. No AWS credentials are given.
docker_socket="${DOCKER_HOST#unix://}"
docker run --detach --name "${SERVER}" --platform linux/arm64 --network host \
  --volume "${docker_socket}:/var/run/docker.sock" \
  --volume "${PROJECT_ROOT}:${PROJECT_ROOT}:ro" --volume "${FOLDER}:${FOLDER}" \
  --env "PATH=${STAND_INS}:/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin" \
  --env STAND_IN_ADDRESS=127.0.0.1 --env "STAND_IN_RELEASE=${FOLDER}/release" \
  --env "SPEEDTEST_HOME=${FOLDER}/home" --env "SETTINGS_FILE=${FOLDER}/server.env" \
  --env "CERTIFICATE_DIR=${FOLDER}/tls" --env STATE_DIR=/var/lib/speedtest \
  --env "COMPOSE_PROJECT=${UPDATE_PROJECT}" \
  --env "LOGS_FILE=${PROJECT_ROOT}/tests/integration/compose.no-cloudwatch.yaml" \
  --env "HTTP_PORT=${HTTP_PORT}" --env "HTTPS_PORT=${HTTPS_PORT}" --env BIND_ADDRESS=127.0.0.1 \
  --env RETRY_SECONDS=1 --env HEALTH_SECONDS=60 \
  --entrypoint sleep "${AMAZON_LINUX_IMAGE}" infinity >/dev/null

log "Running startup.sh"
want_release first "${first}" "${librespeed}"
expect "the first files on the server equal those in the image" "$(files_in_image "${first}")" "$(files_on_server)"
started=${SECONDS}
messages="$(on_server bash "${FOLDER}/home/startup.sh" 2>&1)" || fail "startup.sh failed: ${messages}"
log "startup.sh took $((SECONDS - started)) seconds here"
expect "the first start needs no hand-over" 0 "$(grep -c 'handing over' <<<"${messages}" || true)"
expect "the first release has its own setting" "256 MB" "$(memory_limit)"
expect "the exact Docker package is installed" "${SERVER_DOCKER_PACKAGE}.aarch64" \
  "$(on_server rpm --query docker)"
expect "the exact Compose plugin is installed" "${SERVER_COMPOSE_VERSION#v}" \
  "$(on_server docker compose version --short | sed 's/^v//')"
expect "the first release is running" "${first}" "$(running_nginx)"
expect "the site answers" 200 "$(site_status)"
expect "the CloudWatch log settings are accepted by that Compose version" "awslogs awslogs" \
  "$(on_server env LIBRESPEED_IMAGE=x NGINX_IMAGE=x AWS_REGION=us-east-1 LOG_GROUP=/x \
    ENVIRONMENT=aws PUBLIC_ADDRESS=127.0.0.1 docker compose \
    --file "${PROJECT_ROOT}/docker/compose.server.yaml" --file "${PROJECT_ROOT}/docker/compose.aws.yaml" \
    config | sed -n 's/^ *driver: \(awslogs\)$/\1/p' | tr '\n' ' ' | sed 's/ $//')"
certificate="$(fingerprint)"

log "Updating to a second release"
want_release second "${second}" "${librespeed}"
messages="$(update)" || fail "the update failed: ${messages}"
expect "the second release is running" "${second}" "$(running_nginx)"
expect "the changed setting reached the running container" "200 MB" "$(memory_limit)"
expect "the changed update script took over once" 1 "$(grep -c 'handing over' <<<"${messages}" || true)"
expect "the server has the second release's files" "$(files_in_image "${second}")" "$(files_on_server)"
expect "nothing is left behind" "" "$(left_behind)"
expect "the site answers after the update" 200 "$(site_status)"
expect "the first release is remembered" "NGINX_IMAGE=${first}" \
  "$(on_server grep NGINX_IMAGE /var/lib/speedtest/previous-release)"
expect "the certificate is kept" "${certificate}" "$(fingerprint)"

# Tried while "second" runs, whose setting is not the one in the project's own file.
log "Trying a release that never becomes healthy"
want_release broken "${broken}" "${librespeed}"
result=0
# Writes down every limit seen while the update runs, in bytes, to prove the new one
# was tried. There is no answer in the moment between two containers.
(while :; do nginx_container '{{.HostConfig.Memory}}' 2>/dev/null || true; sleep 0.2; done) >"${FOLDER}/limits-seen" &
watcher=$!
messages="$(update)" || result=$?
kill "${watcher}"
wait "${watcher}" 2>/dev/null || true
expect "the broken release is reported as 'not updated, as it was'" 1 "${result}"
expect "its 128 MB were tried, then the old 200 MB came back" "209715200,134217728,209715200," \
  "$(grep -E '^[0-9]+$' "${FOLDER}/limits-seen" | uniq | tr '\n' ',')"
expect "the broken release was replaced by the previous one" "${second}" "$(running_nginx)"
expect "the running container has the previous setting" "200 MB" "$(memory_limit)"
expect "the previous release's files are back" "$(files_in_image "${second}")" "$(files_on_server)"
expect "the site answers after the failed update" 200 "$(site_status)"
expect "the record on the server names what is running" "NGINX_IMAGE=${second}" \
  "$(on_server grep NGINX_IMAGE /var/lib/speedtest/current-release)"
expect "no registry sign-in is left behind" "" "$(on_server sh -c 'ls -A /root/.docker 2>/dev/null || true')"
expect "nothing is left behind after the failure" "" "$(left_behind)"

log "Cutting an update off, like a power failure"
want_release broken "${broken}" "${librespeed}"
on_server bash "${FOLDER}/home/update.sh" >/dev/null 2>&1 &
cut_off=$!
for _ in $(seq 1 300); do
  [ "$(running_nginx 2>/dev/null)" != "${broken}" ] || break
  sleep 0.1
done
expect "the broken release is being tried" "${broken}" "$(running_nginx)"
on_server sh -c 'for p in /proc/[0-9]*; do
  [ "${p#/proc/}" != $$ ] || continue
  case "$(tr "\0" " " <"$p/cmdline" 2>/dev/null)" in *update.sh*|*docker*compose*) kill -9 "${p#/proc/}" ;; esac
done' 2>/dev/null || true
wait "${cut_off}" || true
expect "the last good release is written down" "NGINX_IMAGE=${second}" \
  "$(on_server grep NGINX_IMAGE /var/lib/speedtest/update-in-progress)"
result=0
messages="$(update)" || result=$?
expect "the next update runs, and is reported as 'not updated'" 1 "${result}"
expect_match "it says that the earlier one was cut off" 'was cut off; the last good release is second' "${messages}"
expect "it went back to the good release, not to the broken one" "${second}" "$(running_nginx)"
expect "the site answers again" 200 "$(site_status)"
expect "the previous files are back again" "$(files_in_image "${second}")" "$(files_on_server)"
on_server sh -c 'rm -rf /tmp/tmp.*'

log "Trying a release that does not bring all its files"
want_release incomplete "${incomplete}" "${librespeed}"
container="$(nginx_container '{{.Id}}')"
result=0
messages="$(update)" || result=$?
expect "the incomplete release is refused" 1 "${result}"
expect_match "the missing file is named" 'compose.aws.yaml is missing' "${messages}"
expect "the running container was not touched" "${container}" "$(nginx_container '{{.Id}}')"
expect "the server's files were not touched" "$(files_in_image "${second}")" "$(files_on_server)"

log "Going back to the first release"
want_release first "${first}" "${librespeed}"
messages="$(update)" || fail "going back failed: ${messages}"
expect "the first release is running again" "${first}" "$(running_nginx)"
expect "the first release's setting is back" "256 MB" "$(memory_limit)"
expect "the first release's files are back" "$(files_in_image "${first}")" "$(files_on_server)"

log "Renewing the certificate"
on_server bash "${FOLDER}/home/renew-certificate.sh" >/dev/null || fail "the renewal failed"
[ "$(fingerprint)" != "${certificate}" ] || fail "the certificate did not change"
pass "nginx serves the renewed certificate"

finished "Server scripts test (stand-ins for AWS)"
