#!/usr/bin/env bash
# Creates the self-signed certificate if there is none yet.
#
#   certificate.sh [--replace] <IPv4 address> <folder>
#
# An existing certificate is kept unless --replace is given. The private key is
# created here, stays readable by root only, and is never printed.
set -euo pipefail

readonly VALID_DAYS=365

say() {
  printf '{"timestamp":"%s","severity":"%s","service":"certificate","message":"%s"}\n' \
    "$(date -u +%Y-%m-%dT%H:%M:%S+00:00)" "$1" "$2"
}

die() {
  say error "$1" >&2
  exit 1
}

is_ipv4() {
  local part parts
  [[ "$1" =~ ^[0-9]{1,3}(\.[0-9]{1,3}){3}$ ]] || return 1
  IFS=. read -r -a parts <<<"$1"
  for part in "${parts[@]}"; do
    [ "$((10#${part}))" -le 255 ] || return 1
  done
}

replace=no
if [ "${1:-}" = "--replace" ]; then
  replace=yes
  shift
fi
[ $# -eq 2 ] || die "usage: certificate.sh [--replace] ADDRESS FOLDER"
address="$1"
folder="$2"
is_ipv4 "${address}" || die "not an IPv4 address: ${address}"

if [ -s "${folder}/server.crt" ] && [ -s "${folder}/server.key" ] && [ "${replace}" = no ]; then
  say info "existing certificate kept"
else
  umask 077
  mkdir -p "${folder}"
  chmod 0700 "${folder}"
  # Written beside the old files and moved into place, so a failure half-way
  # leaves the working certificate untouched.
  staging="$(mktemp -d "${folder}/.new.XXXXXX")"
  trap 'rm -rf "${staging}"' EXIT
  openssl req -x509 -newkey ec -pkeyopt ec_paramgen_curve:prime256v1 -noenc \
    -days "${VALID_DAYS}" \
    -subj "/CN=${address}" \
    -addext "subjectAltName=IP:${address}" \
    -addext "basicConstraints=critical,CA:FALSE" \
    -addext "keyUsage=critical,digitalSignature" \
    -addext "extendedKeyUsage=serverAuth" \
    -keyout "${staging}/server.key" -out "${staging}/server.crt" 2>/dev/null ||
    die "openssl could not create the certificate"
  chmod 0600 "${staging}/server.key"
  chmod 0644 "${staging}/server.crt"
  mv -f "${staging}/server.key" "${folder}/server.key"
  mv -f "${staging}/server.crt" "${folder}/server.crt"
  say info "new certificate created for ${address}"
fi

expiry="$(openssl x509 -in "${folder}/server.crt" -noout -enddate)" ||
  die "the certificate cannot be read"
say info "certificate expires on ${expiry#notAfter=}"
