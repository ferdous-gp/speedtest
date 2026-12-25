#!/usr/bin/env bash
# Fails if anything the project downloads is not pinned to an exact version.
#
#   bash scripts/check-pins.sh [folder]
#
# It searches for the text "${NAME}" itself, so single quotes are meant.
# shellcheck disable=SC2016
set -euo pipefail

cd "${1:-$(dirname "$0")/..}"
problems=0

problem() {
  printf 'NOT PINNED  %s\n' "$1" >&2
  problems=$((problems + 1))
}

[ -f versions.env ] || {
  echo "ERROR: versions.env not found" >&2
  exit 1
}

value() {
  sed -n "s/^$1=//p" versions.env
}

# Images: name:version@sha256:digest
while IFS='=' read -r name image; do
  case "${image}" in
    *:latest | *:latest@*) problem "${name}=${image}" ;;
    *)
      grep -Eq '^[a-z0-9./_-]+:[A-Za-z0-9._-]*[0-9][A-Za-z0-9._-]*@sha256:[0-9a-f]{64}$' <<<"${image}" ||
        problem "${name}=${image}"
      ;;
  esac
done < <(grep -E '^[A-Z_]+_IMAGE=' versions.env || true)

# expect_format <name> <pattern>
expect_format() {
  grep -Eq "$2" <<<"$(value "$1")" || problem "$1=$(value "$1")"
}
expect_format LIBRESPEED_VERSION '^v[0-9]+\.[0-9]+\.[0-9]+$'
expect_format SERVER_OS_RELEASE '^[0-9]{4}\.[0-9]+\.[0-9]{8}$'
expect_format SERVER_DOCKER_PACKAGE '^docker-[0-9]+\.[0-9]+\.[0-9]+-[0-9A-Za-z._]+$'
expect_format SERVER_COMPOSE_VERSION '^v[0-9]+\.[0-9]+\.[0-9]+$'
expect_format SERVER_COMPOSE_SHA256 '^[0-9a-f]{64}$'
# Empty until the person approves an image. scripts/deploy.sh refuses an empty one.
expect_format SERVER_AMI_ID '^(ami-[0-9a-f]{8,17})?$'

# Dockerfiles: every base image is a variable from versions.env, or an earlier stage.
while IFS= read -r file; do
  stages=" "
  while read -r _ image _ stage; do
    case "${stages}" in *" ${image} "*) continue ;; esac
    name="$(printf '%s' "${image}" | sed -n 's/^\${\([A-Z_]*\)}$/\1/p')"
    { [ -n "${name}" ] && [ -n "$(value "${name}")" ]; } || problem "${file}: FROM ${image}"
    stages="${stages}${stage:-none} "
  done < <(grep -E '^FROM ' "${file}" || true)
done < <(find docker tests -name 'Dockerfile' -o -name '*.Dockerfile' | sort)

# Alpine packages: one on each line, with its version.
while IFS= read -r file; do
  while read -r package _; do
    grep -Eq '^[a-z0-9_.-]+=[0-9][A-Za-z0-9._]*-r[0-9]+$' <<<"${package}" || problem "${file}: ${package}"
  done < <(awk '/apk add/ { inside = /\\$/; next } inside { print; inside = /\\$/ }' "${file}")
  ! grep -Eq 'apk (upgrade|add .*[^\\]$)' "${file}" || problem "${file}: apk without versions on their own lines"
done < <(find docker tests -name 'Dockerfile' -o -name '*.Dockerfile' | sort)

while IFS= read -r line; do
  problem "${line}"
done < <(find compose.yaml docker -name '*.yaml' -exec grep -HnE '^ +image:' {} + | grep -vF 'image: ${' || true)

# Terraform: exact versions, and a lock file with checksums for every module.
for module in infra/*/; do
  [ -f "${module}versions.tf" ] || continue
  while IFS= read -r line; do
    grep -Eq '"[0-9]+\.[0-9]+\.[0-9]+"$' <<<"${line}" || problem "${module}versions.tf: ${line}"
  done < <(grep -E '^ *(required_)?version *=' "${module}versions.tf" || true)
  grep -Eq '^ *required_version *=' "${module}versions.tf" || problem "${module}versions.tf: no required_version"
  sources="$(grep -Ec '^ *source *=' "${module}versions.tf" || true)"
  versions="$(grep -Ec '^ *version *=' "${module}versions.tf" || true)"
  [ "${sources}" = "${versions}" ] || problem "${module}versions.tf: a provider without a version"
  [ -f "${module}.terraform.lock.hcl" ] || problem "${module}: no .terraform.lock.hcl"
done

# npm packages: exact versions and a lock file.
while IFS= read -r file; do
  [ -f "$(dirname "${file}")/package-lock.json" ] || problem "${file}: no package-lock.json"
  while IFS= read -r line; do problem "${file}: ${line}"; done < <(
    sed -n '/ependencies"/,/}/p' "${file}" | grep -E '": *"' | grep -Ev '": *"[0-9]+\.[0-9]+\.[0-9]+",?$' || true
  )
done < <(find docker tests -name package.json -not -path '*/node_modules/*' | sort)

if [ "${problems}" -gt 0 ]; then
  echo "Pin check: ${problems} problems" >&2
  exit 1
fi
echo "Pin check: everything is pinned"
[ -n "$(value SERVER_AMI_ID)" ] ||
  echo "Note: SERVER_AMI_ID is still empty, so scripts/deploy.sh will refuse to deploy"
