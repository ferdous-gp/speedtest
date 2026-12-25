#!/usr/bin/env bash
# The CloudWatch log settings of docker/compose.aws.yaml, used for real by the
# server's exact Docker and Compose versions, with LocalStack as CloudWatch.
#
# The server is an Amazon Linux container with its own Docker. It is cut off from the
# internet before that Docker starts, so no log can reach a real AWS account. This does
# not prove real CloudWatch, the server's own permissions, or the metadata address.
set -euo pipefail
# shellcheck source=tests/integration/lib.sh
. "$(dirname "$0")/lib.sh"

readonly REGISTRY_PORT="${CHECK_REGISTRY_PORT:-15000}"
readonly SERVER="${TEST_PROJECT}-log-server"
readonly REGISTRY_CONTAINER="${TEST_PROJECT}-registry"
readonly FOLDER="${WORK_DIR}/log-test"
readonly LOG_GROUP=/speedtest/site

cleanup() {
  docker rm --force --volumes "${SERVER}" "${REGISTRY_CONTAINER}" >/dev/null 2>&1 || true
  docker image ls --format '{{.Repository}}:{{.Tag}}' | { grep "^127.0.0.1:${REGISTRY_PORT}/" || true; } |
    while read -r image; do docker image rm "${image}" >/dev/null 2>&1 || true; done
  stop_site
  rm -rf "${FOLDER}"
}
trap cleanup EXIT
cleanup
mkdir -p "${FOLDER}"

on_server() {
  docker exec "${SERVER}" "$@"
}

# push <image> <name>: prints the address that the test server uses, with the digest.
push() {
  local target="127.0.0.1:${REGISTRY_PORT}/speedtest/$2" digest
  docker tag "$1" "${target}:logs"
  docker push --quiet "${target}:logs" >/dev/null || fail "could not push ${target}"
  digest="$(docker image inspect --format '{{range .RepoDigests}}{{println .}}{{end}}' "${target}:logs" |
    grep "^${target}@" | head -n 1)"
  printf 'registry:5000/speedtest/%s@%s' "$2" "${digest#*@}"
}

update() {
  on_server env "PATH=/stand-ins:/usr/local/bin:/usr/sbin:/usr/bin" STAND_IN_RELEASE=/test/release \
    RETRY_SECONDS=1 "$@" bash /opt/speedtest/update.sh 2>&1
}

# server_container <service> <what to show>
server_container() {
  on_server docker inspect --format "$2" "speedtest-$1-1"
}

log "Installing the server's Docker and Compose versions"
site build librespeed nginx >/dev/null 2>&1 || fail "could not build the images"
start_emulator
# --privileged is what running Docker inside a container needs. The server gets no
# folder of this computer that it can write to.
docker run --detach --name "${SERVER}" --platform linux/arm64 --privileged --volume /var/lib/docker \
  --volume "${PROJECT_ROOT}/tests/integration/server-stand-ins:/stand-ins:ro" \
  --volume "${PROJECT_ROOT}/tests/integration/start-docker.sh:/start-docker.sh:ro" \
  --volume "${FOLDER}:/test:ro" --entrypoint sleep "${AMAZON_LINUX_IMAGE}" infinity >/dev/null
on_server dnf --quiet --assumeyes --releasever="${SERVER_OS_RELEASE}" install \
  "${SERVER_DOCKER_PACKAGE}" openssl >/dev/null 2>&1 || fail "could not install Docker"
on_server sh -c "curl -fsSL -o /tmp/compose \
    https://github.com/docker/compose/releases/download/${SERVER_COMPOSE_VERSION}/docker-compose-linux-aarch64 &&
  echo '${SERVER_COMPOSE_SHA256}  /tmp/compose' | sha256sum --check --status &&
  install -D -m 0755 /tmp/compose /usr/local/lib/docker/cli-plugins/docker-compose" ||
  fail "could not install Docker Compose"

docker run --detach --name "${REGISTRY_CONTAINER}" \
  --publish "127.0.0.1:${REGISTRY_PORT}:5000" "${REGISTRY_IMAGE}" >/dev/null
docker network connect --alias registry "${EMULATOR_NETWORK}" "${REGISTRY_CONTAINER}"
for _ in 1 2 3 4 5 6 7 8 9 10; do
  curl --silent --fail --output /dev/null "http://127.0.0.1:${REGISTRY_PORT}/v2/" && break
  sleep 1
done
nginx_image="$(push "${NGINX_IMAGE}" nginx)"
librespeed_image="$(push "${LIBRESPEED_IMAGE}" librespeed)"
printf 'RELEASE_ID=logs\nNGINX_IMAGE=%s\nLIBRESPEED_IMAGE=%s\n' \
  "${nginx_image}" "${librespeed_image}" >"${FOLDER}/release"

log "Cutting the server off from the internet, then starting its Docker"
docker network connect "${EMULATOR_NETWORK}" "${SERVER}"
docker network disconnect bridge "${SERVER}"
if on_server curl --silent --output /dev/null --max-time 5 https://logs.us-east-1.amazonaws.com/; then
  fail "the test server can still reach AWS"
fi
pass "the test server cannot reach AWS"
docker exec --detach "${SERVER}" bash /start-docker.sh
started=${SECONDS}
until on_server docker info >/dev/null 2>&1; do
  [ $((SECONDS - started)) -lt 60 ] ||
    fail "Docker did not start in the test server: $(on_server tail -n 3 /var/log/docker.log)"
  sleep 1
done
version="${SERVER_DOCKER_PACKAGE#docker-}"
expect "the server's exact Docker version is running" "${version%%-*}" \
  "$(on_server docker version --format '{{.Server.Version}}')"

# The normal folders and files of a real server, and no LOGS_FILE.
on_server mkdir -p /opt/speedtest /etc/speedtest
for file in "${PROJECT_ROOT}"/scripts/server/*.sh "${PROJECT_ROOT}"/docker/compose.{server,aws}.yaml; do
  docker cp --quiet "${file}" "${SERVER}:/opt/speedtest/"
done
printf '%s\n' AWS_REGION=us-east-1 ENVIRONMENT=aws REGISTRY=registry:5000 PUBLIC_ADDRESS=127.0.0.1 \
  RELEASE_PARAMETER=/speedtest/release "LOG_GROUP=${LOG_GROUP}" >"${FOLDER}/server.env"
docker cp --quiet "${FOLDER}/server.env" "${SERVER}:/etc/speedtest/server.env"
on_server bash /opt/speedtest/certificate.sh 127.0.0.1 /etc/speedtest/tls >/dev/null

# "non-blocking" also counts here: the site starts, and only Docker's own log tells.
log "First start without a log group"
messages="$(update)" || fail "the first start failed: ${messages}"
expect "the site starts although CloudWatch refuses its logs" healthy \
  "$(server_container nginx '{{.State.Health.Status}}')"
docker_log="$(on_server grep -m 1 ResourceNotFoundException /var/log/docker.log || true)"
expect_match "Docker's own log names the cause" 'ResourceNotFoundException' "${docker_log}"
log "Docker's own log says: ${docker_log}"
# Without this, "Docker accepts the settings" would prove nothing.
expect_match "Docker refuses a log option it does not know" 'unknown log opt' \
  "$(on_server docker create --log-driver awslogs --log-opt "awslogs-group=${LOG_GROUP}" \
    --log-opt cache-max-sise=10m "${nginx_image}" 2>&1 || true)"

log "Starting once without CloudWatch, as the deploy guide says"
messages="$(update LOGS_FILE=none)" || fail "the start without CloudWatch failed: ${messages}"
expect "the logs stay on the server" "json-file json-file" \
  "$(server_container nginx '{{.HostConfig.LogConfig.Type}}') $(server_container librespeed '{{.HostConfig.LogConfig.Type}}')"

log "Starting with the CloudWatch settings"
emulator_aws logs create-log-group --log-group-name "${LOG_GROUP}"
messages="$(update)" || fail "the start with CloudWatch failed: ${messages}"
for service in nginx librespeed; do
  expect "${service} is healthy with the CloudWatch settings" healthy \
    "$(server_container "${service}" '{{.State.Health.Status}}')"
  # Both sides are sorted "name=value" lines. Only the address of LocalStack is added.
  # The $ signs belong to Docker's template and to node, not to this script.
  # shellcheck disable=SC2016
  wanted="$(on_server env LIBRESPEED_IMAGE=x NGINX_IMAGE=x AWS_REGION=us-east-1 "LOG_GROUP=${LOG_GROUP}" \
    ENVIRONMENT=aws PUBLIC_ADDRESS=127.0.0.1 docker compose --file /opt/speedtest/compose.server.yaml \
    --file /opt/speedtest/compose.aws.yaml config --format json |
    docker run --rm --interactive --network none "${NODE_IMAGE}" node -e '
      const { driver, options } = JSON.parse(require("fs").readFileSync(0)).services[process.argv[1]].logging;
      const all = { ...options, "awslogs-endpoint": "http://localstack:4566" };
      console.log([driver, ...Object.keys(all).sort().map((key) => `${key}=${all[key]}`)].join("\n"));' "${service}")"
  # shellcheck disable=SC2016
  expect "${service} runs with exactly the options of compose.aws.yaml" "${wanted}" \
    "$(server_container "${service}" '{{.HostConfig.LogConfig.Type}}{{range $k, $v := .HostConfig.LogConfig.Config}}{{printf "\n%s=%s" $k $v}}{{end}}')"
done

event="log-check-$(date +%s)"
on_server curl --insecure --silent --output /dev/null --max-time 10 "https://127.0.0.1/${event}"
on_server curl --insecure --silent --output /dev/null --max-time 10 https://127.0.0.1/backend/empty.php
# arrived <stream> <text>: the first log line with that text. Docker sends every 5
# seconds. The search is done here, because LocalStack ignores a filter pattern.
arrived() {
  local lines line=""
  for _ in $(seq 1 15); do
    lines="$(emulator_aws logs filter-log-events --log-group-name "${LOG_GROUP}" --log-stream-names "$1" \
      --query 'events[].[message]' --output text)" || fail "could not read the logs from LocalStack"
    line="$(grep -F -m 1 -- "$2" <<<"${lines}")" || line=""
    [ -z "${line}" ] || break
    sleep 2
  done
  printf '%s' "${line}"
}
expect_match "a request arrives in the nginx stream, as JSON" "^\{.*\"service\":\"nginx\".*\"path\":\"/${event}\"" \
  "$(arrived nginx "${event}")"
expect_match "a request arrives in the librespeed stream, as JSON" '^\{.*"path":"/backend/empty.php"' \
  "$(arrived librespeed '"/backend/empty.php"')"
expect_match "docker logs still works on the server" "${event}" "$(on_server docker logs speedtest-nginx-1 2>&1)"

finished "CloudWatch log settings (LocalStack, not real AWS)"
