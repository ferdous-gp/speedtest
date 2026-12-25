#!/usr/bin/env bats
# scripts/server/startup.sh, certificate.sh and renew-certificate.sh, with
# stand-ins for the network, dnf and systemctl. The certificates are real.
# Variables inside a stand-in are its own, so single quotes are meant.
# shellcheck disable=SC2016
bats_require_minimum_version 1.5.0

setup() {
  load stand-ins
  refuse_outside_commands
  export WORLD="${BATS_TEST_TMPDIR}/world"
  export SPEEDTEST_HOME="${BATS_TEST_TMPDIR}/home"
  export SETTINGS_FILE="${BATS_TEST_TMPDIR}/server.env"
  export CERTIFICATE_DIR="${BATS_TEST_TMPDIR}/tls"
  export PLUGIN_DIR="${BATS_TEST_TMPDIR}/plugins"
  export ATTEMPTS=3 ADDRESS_ATTEMPTS=4 RETRY_SECONDS=0
  mkdir -p "${WORLD}" "${SPEEDTEST_HOME}"
  cp /project/scripts/server/certificate.sh "${SPEEDTEST_HOME}/"
  # update.sh has its own tests.
  echo 'echo "update.sh" >>"${CALLS}"' >"${SPEEDTEST_HOME}/update.sh"

  printf 'fake plugin' >"${WORLD}/plugin"
  write_settings "$(sha256sum "${WORLD}/plugin" | cut -d ' ' -f 1)"
  echo 203.0.113.10 >"${WORLD}/addresses"

  stand_in dnf 'exit 0'
  stand_in systemctl 'exit 0'
  # Gives the next line of $WORLD/addresses at each call, then repeats the last.
  stand_in curl '
    case "$*" in
      *latest/api/token*) echo fake-token ;;
      *public-ipv4*)
        head -n 1 "${WORLD}/addresses"
        [ "$(wc -l <"${WORLD}/addresses")" -le 1 ] || sed -i 1d "${WORLD}/addresses" ;;
      *docker-compose-linux-aarch64*)
        while [ "$1" != --output ]; do shift; done
        cp "${WORLD}/plugin" "$2" ;;
      *) echo "unexpected call" >&2; exit 97 ;;
    esac'
}

write_settings() {
  printf '%s\n' PUBLIC_ADDRESS=203.0.113.10 SERVER_OS_RELEASE=2023.1 \
    SERVER_DOCKER_PACKAGE=docker-1.2.3 SERVER_COMPOSE_VERSION=v1.2.3 \
    "SERVER_COMPOSE_SHA256=$1" >"${SETTINGS_FILE}"
}

run_startup() {
  run bash /project/scripts/server/startup.sh
}

fingerprint() {
  openssl x509 -in "${CERTIFICATE_DIR}/server.crt" -noout -fingerprint -sha256
}

@test "a new server is prepared in the right order" {
  run_startup
  [ "${status}" -eq 0 ]
  called '^dnf --assumeyes --releasever=2023.1 install docker-1.2.3 openssl$'
  [ "$(cat "${PLUGIN_DIR}/docker-compose")" = "fake plugin" ]
  [ -x "${PLUGIN_DIR}/docker-compose" ]
  [ "$(grep -E '^(dnf|systemctl|update)' "${CALLS}" | cut -d ' ' -f 1 | tr '\n' ' ')" = "dnf systemctl update.sh " ]
}

@test "it waits until the Elastic IP is attached" {
  printf '%s\n' 198.51.100.1 198.51.100.1 203.0.113.10 >"${WORLD}/addresses"
  run_startup
  [ "${status}" -eq 0 ]
  [ "$(count_calls public-ipv4)" -eq 3 ]
}

@test "it gives up when the address never changes, before installing anything" {
  echo 198.51.100.1 >"${WORLD}/addresses"
  run_startup
  [ "${status}" -eq 1 ]
  [[ "${output}" == *"not the expected 203.0.113.10"* ]]
  [ "$(count_calls public-ipv4)" -eq 4 ]
  not_called '^dnf'
}

@test "a download with the wrong checksum is not installed" {
  write_settings "$(printf '0%.0s' {1..64})"
  run_startup
  [ "${status}" -eq 1 ]
  [[ "${output}" == *"does not match its checksum"* ]]
  [ ! -e "${PLUGIN_DIR}/docker-compose" ]
  not_called 'update.sh'
}

@test "a package that cannot be installed stops it after a few attempts" {
  stand_in dnf 'exit 1'
  run_startup
  [ "${status}" -eq 1 ]
  [ "$(count_calls '^dnf')" -eq 3 ]
  not_called 'update.sh'
}

@test "the certificate has the right address, lifetime and permissions" {
  run_startup
  [ "${status}" -eq 0 ]
  openssl x509 -in "${CERTIFICATE_DIR}/server.crt" -noout -ext subjectAltName | grep -q 'IP Address:203.0.113.10'
  [[ "${output}" == *"certificate expires on"* ]]
  [[ "${output}" != *"PRIVATE KEY"* ]]
  [ "$(stat -c %a "${CERTIFICATE_DIR}/server.key")" = 600 ]
  [ "$(stat -c %a "${CERTIFICATE_DIR}")" = 700 ]
  openssl x509 -in "${CERTIFICATE_DIR}/server.crt" -noout -checkend $((364 * 86400))
  run ! openssl x509 -in "${CERTIFICATE_DIR}/server.crt" -noout -checkend $((366 * 86400))
}

@test "running it again keeps the certificate" {
  run_startup
  local before
  before="$(fingerprint)"
  run_startup
  [ "${status}" -eq 0 ]
  [ "$(fingerprint)" = "${before}" ]
}

@test "a bad address makes no certificate" {
  run bash "${SPEEDTEST_HOME}/certificate.sh" 203.0.113.999 "${CERTIFICATE_DIR}"
  [ "${status}" -eq 1 ]
  [ ! -e "${CERTIFICATE_DIR}" ]
}

@test "a renewal that nginx cannot load is an error" {
  bash "${SPEEDTEST_HOME}/certificate.sh" 203.0.113.10 "${CERTIFICATE_DIR}"
  local before
  before="$(fingerprint)"
  stand_in docker 'case "$1" in ps) echo container ;; *) exit 1 ;; esac'
  run bash /project/scripts/server/renew-certificate.sh
  [ "${status}" -eq 1 ]
  [[ "${output}" == *"nginx could not load it"* ]]
  [ "$(fingerprint)" != "${before}" ]
}
