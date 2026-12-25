# shellcheck shell=bash
# Shared helpers for the scripts that run on the person's computer.
# Sourced, never run. Works with bash 3.2, which macOS ships.

PROJECT_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
WORK_DIR="${PROJECT_ROOT}/.work"

log() {
  printf '%s %s\n' "$(date -u +%H:%M:%S)" "$*"
}

fail() {
  printf 'ERROR: %s\n' "$*" >&2
  exit 1
}

# Lists what is not committed. The workflow's notes in aidlc/ change all the time and are
# in no image and not on the server, so they do not count.
uncommitted_changes() {
  git status --porcelain -- . ':(exclude)aidlc'
}

load_versions() {
  set -a
  # shellcheck source=/dev/null
  . "${PROJECT_ROOT}/versions.env"
  set +a
}

# Every image this project pulls is public. An empty, project-local Docker
# config means no personal registry sign-in is used or needed, and none can
# reach a container.
use_public_docker_config() {
  local host plugins
  command -v docker >/dev/null 2>&1 || fail "Docker is not installed."
  if [ -z "${DOCKER_HOST:-}" ]; then
    host="$(docker context inspect --format '{{.Endpoints.docker.Host}}')" ||
      fail "Could not read the current Docker context."
    export DOCKER_HOST="${host}"
  fi
  plugins="${HOME}/.docker/cli-plugins"
  mkdir -p "${WORK_DIR}/docker-config"
  printf '{"auths":{},"cliPluginsExtraDirs":["%s"]}\n' "${plugins}" \
    >"${WORK_DIR}/docker-config/config.json"
  export DOCKER_CONFIG="${WORK_DIR}/docker-config"
  docker info >/dev/null 2>&1 || fail "Docker is not running."
}

# Settings for containers on this computer. Values already set win over .env, and
# .env wins over the defaults here. Containers listen on this computer only.
use_local_settings() {
  local name
  if [ -f "${PROJECT_ROOT}/.env" ]; then
    for name in HTTP_PORT HTTPS_PORT PUBLIC_ADDRESS; do
      if [ -z "${!name:-}" ]; then
        export "${name}=$(sed -n "s/^${name}=//p" "${PROJECT_ROOT}/.env" | tail -n 1)"
      fi
    done
  fi
  export HTTP_PORT="${HTTP_PORT:-8090}"
  export HTTPS_PORT="${HTTPS_PORT:-8453}"
  export PUBLIC_ADDRESS="${PUBLIC_ADDRESS:-127.0.0.1}"
  export BIND_ADDRESS=127.0.0.1
  export ENVIRONMENT=local
  export CERTIFICATE_DIR=certificate
  export LIBRESPEED_IMAGE=speedtest-librespeed:local
  export NGINX_IMAGE=speedtest-nginx:local
}

# compose <project name> <arguments...>
compose() {
  local project="$1"
  shift
  docker compose --env-file "${PROJECT_ROOT}/versions.env" \
    --project-name "${project}" --file "${PROJECT_ROOT}/compose.yaml" "$@"
}
