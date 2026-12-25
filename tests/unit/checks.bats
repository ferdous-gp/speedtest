#!/usr/bin/env bats
# scripts/check-pins.sh and scripts/check-secrets.sh, on a small copy of the project
# that each test spoils in one way.
bats_require_minimum_version 1.5.0

setup() {
  COPY="${BATS_TEST_TMPDIR}/copy"
  mkdir -p "${COPY}"
  tar -C /project --exclude=node_modules --exclude=.terraform -cf - \
    versions.env compose.yaml docker infra tests/shell.Dockerfile tests/browser .gitignore |
    tar -C "${COPY}" -xf -
  git -C "${COPY}" init --quiet
}

pins() {
  run bash /project/scripts/check-pins.sh "${COPY}"
}

secrets() {
  run bash /project/scripts/check-secrets.sh "${COPY}"
}

# swap <file> <sed expression>: and make sure that it changed something.
swap() {
  local before
  before="$(sha256sum "${COPY}/$1")"
  sed -i -E "$2" "${COPY}/$1"
  [ "$(sha256sum "${COPY}/$1")" != "${before}" ]
}

@test "a clean project passes both checks" {
  pins
  [ "${status}" -eq 0 ]
  secrets
  [ "${status}" -eq 0 ]
}

@test "an image without a digest, or with the latest tag, is caught" {
  swap versions.env 's/^(NODE_IMAGE=[^@]*)@.*/\1/'
  swap versions.env 's/^(BATS_IMAGE=[^:]*):[^@]*/\1:latest/'
  pins
  [ "${status}" -eq 1 ]
  [[ "${output}" == *"NODE_IMAGE"* ]]
  [[ "${output}" == *"BATS_IMAGE"* ]]
}

@test "an image named directly in a Dockerfile or Compose file is caught" {
  swap docker/nginx/Dockerfile 's/^FROM \$\{NGINX_BASE_IMAGE\}/FROM nginx:latest/'
  swap compose.yaml 's/^( +image: )\$\{LOCALSTACK_IMAGE.*/\1localstack\/localstack/'
  pins
  [ "${status}" -eq 1 ]
  [[ "${output}" == *"FROM nginx:latest"* ]]
  [[ "${output}" == *"image: localstack/localstack"* ]]
}

@test "a loose Terraform provider version, or no lock file, is caught" {
  swap infra/site/versions.tf 's/version = "6/version = "~> 6/'
  rm "${COPY}/infra/registry/.terraform.lock.hcl"
  pins
  [ "${status}" -eq 1 ]
  [[ "${output}" == *"infra/site/versions.tf"* ]]
  [[ "${output}" == *"infra/registry/: no .terraform.lock.hcl"* ]]
}

@test "loose server versions are caught" {
  swap versions.env 's/^SERVER_DOCKER_PACKAGE=.*/SERVER_DOCKER_PACKAGE=docker/'
  swap versions.env 's/^SERVER_AMI_ID=.*/SERVER_AMI_ID=newest/'
  swap tests/browser/package.json 's/": "([0-9]+\.[0-9]+\.[0-9]+)"/": "^\1"/'
  pins
  [ "${status}" -eq 1 ]
  [[ "${output}" == *"SERVER_DOCKER_PACKAGE"* ]]
  [[ "${output}" == *"SERVER_AMI_ID"* ]]
  [[ "${output}" == *"package.json"* ]]
}

@test "keys and tokens are caught, and not printed" {
  # Put together here, so this file does not look like a secret itself.
  printf -- '-----BEGIN %s KEY-----\nabc\n' "EC PRIVATE" >"${COPY}/notes.txt"
  printf 'id = "%s%s"\n' AKIA ABCDEFGHIJKLMNOP >"${COPY}/docker/settings.txt"
  secrets
  [ "${status}" -eq 1 ]
  [[ "${output}" == *"notes.txt:1"* ]]
  [[ "${output}" == *"docker/settings.txt:1"* ]]
  [[ "${output}" != *ABCDEFGHIJKLMNOP* ]]
}

@test "state, settings and key files are caught when git would track them" {
  local file
  for file in infra/site/terraform.tfstate infra/site/site.tfvars infra/site/site.tfplan server.key .env; do
    echo x >"${COPY}/${file}"
    git -C "${COPY}" add --force "${file}"
  done
  secrets
  [ "${status}" -eq 1 ]
  for file in infra/site/terraform.tfstate infra/site/site.tfvars infra/site/site.tfplan server.key .env; do
    [[ "${output}" == *"${file}"* ]]
  done
}

@test "the same files are fine while git ignores them" {
  echo x >"${COPY}/infra/site/site.tfvars"
  mkdir "${COPY}/state"
  echo x >"${COPY}/state/site.tfstate"
  secrets
  [ "${status}" -eq 0 ]
}

@test "an Alpine package without a version is caught" {
  swap docker/nginx/Dockerfile 's/^( +zlib)=[^ ]*/\1/'
  pins
  [ "${status}" -eq 1 ]
  [[ "${output}" == *"docker/nginx/Dockerfile: zlib"* ]]
}
