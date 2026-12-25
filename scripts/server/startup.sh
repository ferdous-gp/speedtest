#!/usr/bin/env bash
# Prepares a new server: waits for its address, installs Docker, creates the
# certificate, then starts the site. Runs once at first start.
#
# If it failed, fix the cause and run it again through Session Manager:
#   sudo /opt/speedtest/startup.sh
# It is safe to run more than once.
set -euo pipefail

SPEEDTEST_HOME="${SPEEDTEST_HOME:-/opt/speedtest}"
SETTINGS_FILE="${SETTINGS_FILE:-/etc/speedtest/server.env}"
CERTIFICATE_DIR="${CERTIFICATE_DIR:-/etc/speedtest/tls}"
PLUGIN_DIR="${PLUGIN_DIR:-/usr/local/lib/docker/cli-plugins}"
METADATA_URL="${METADATA_URL:-http://169.254.169.254}"
ATTEMPTS="${ATTEMPTS:-5}"
ADDRESS_ATTEMPTS="${ADDRESS_ATTEMPTS:-120}"
RETRY_SECONDS="${RETRY_SECONDS:-5}"

say() {
  printf '{"timestamp":"%s","severity":"%s","service":"startup","message":"%s"}\n' \
    "$(date -u +%Y-%m-%dT%H:%M:%S+00:00)" "$1" "$2"
}

die() {
  say error "$1" >&2
  exit 1
}

# retry <what> <command...>
retry() {
  local what="$1" attempt
  shift
  for attempt in $(seq "${ATTEMPTS}"); do
    if "$@"; then return 0; fi
    say warn "${what} failed, attempt ${attempt} of ${ATTEMPTS}"
    [ "${attempt}" -eq "${ATTEMPTS}" ] || sleep "${RETRY_SECONDS}"
  done
  return 1
}

current_public_address() {
  local token
  token="$(curl --silent --fail --max-time 5 --request PUT \
    --header 'X-aws-ec2-metadata-token-ttl-seconds: 60' \
    "${METADATA_URL}/latest/api/token")" || return 1
  curl --silent --fail --max-time 5 --header "X-aws-ec2-metadata-token: ${token}" \
    "${METADATA_URL}/latest/meta-data/public-ipv4"
}

# Downloads made while the address changes would break, so wait for the change.
wait_for_address() {
  local attempt address=""
  for attempt in $(seq "${ADDRESS_ATTEMPTS}"); do
    address="$(current_public_address)" || address=""
    if [ "${address}" = "${PUBLIC_ADDRESS}" ]; then
      say info "public address is ${address}"
      return 0
    fi
    [ "${attempt}" -eq "${ADDRESS_ATTEMPTS}" ] || sleep "${RETRY_SECONDS}"
  done
  die "the public address is '${address}', not the expected ${PUBLIC_ADDRESS}"
}

# dnf checks the packages' signatures itself.
install_docker() {
  retry "installing ${SERVER_DOCKER_PACKAGE}" \
    dnf --assumeyes --releasever="${SERVER_OS_RELEASE}" install \
    "${SERVER_DOCKER_PACKAGE}" openssl ||
    die "could not install ${SERVER_DOCKER_PACKAGE}"
}

install_compose() {
  local download url
  url="https://github.com/docker/compose/releases/download/${SERVER_COMPOSE_VERSION}/docker-compose-linux-aarch64"
  download="$(mktemp)"
  retry "downloading Docker Compose" \
    curl --silent --show-error --fail --location --max-time 300 --output "${download}" "${url}" ||
    die "could not download Docker Compose ${SERVER_COMPOSE_VERSION}"
  if ! printf '%s  %s\n' "${SERVER_COMPOSE_SHA256}" "${download}" | sha256sum --check --status; then
    rm -f "${download}"
    die "Docker Compose ${SERVER_COMPOSE_VERSION} does not match its checksum"
  fi
  install -D -m 0755 "${download}" "${PLUGIN_DIR}/docker-compose"
  rm -f "${download}"
  say info "installed Docker Compose ${SERVER_COMPOSE_VERSION}"
}

start_docker() {
  retry "starting Docker" systemctl enable --now docker || die "could not start Docker"
}

main() {
  [ -r "${SETTINGS_FILE}" ] || die "missing ${SETTINGS_FILE}"
  set -a
  # shellcheck source=/dev/null
  . "${SETTINGS_FILE}"
  set +a
  local name
  for name in PUBLIC_ADDRESS SERVER_OS_RELEASE SERVER_DOCKER_PACKAGE \
    SERVER_COMPOSE_VERSION SERVER_COMPOSE_SHA256; do
    [ -n "${!name:-}" ] || die "${name} is not set in ${SETTINGS_FILE}"
  done

  wait_for_address
  install_docker
  install_compose
  start_docker
  bash "${SPEEDTEST_HOME}/certificate.sh" "${PUBLIC_ADDRESS}" "${CERTIFICATE_DIR}" ||
    die "could not create the certificate"
  bash "${SPEEDTEST_HOME}/update.sh" || die "could not start the site"
  say info "startup finished"
}

main "$@"
