#!/usr/bin/env bash
# Fails if a key, a credential, Terraform state or a filled-in settings file is
# tracked by git, or would be by the next "git add".
#
#   bash scripts/check-secrets.sh [folder]
#
# Outside a git repository every file is checked. Only file names and line numbers
# are printed, never what was found.
set -euo pipefail

cd "${1:-$(dirname "$0")/..}"
problems=0

problem() {
  printf 'SECRET?  %s\n' "$1" >&2
  problems=$((problems + 1))
}

list_files() {
  if [ -e .git ]; then
    git ls-files --cached --others --exclude-standard
  else
    find . -type f -not -path './.work/*' -not -path './reports/*' | sed 's|^\./||'
  fi
}

# LibreSpeed's own files are known by their checksums, whatever their names are.
is_vendored() {
  [ -f vendor/librespeed.sha256 ] && grep -qE "^[0-9a-f]{64}  ${1#vendor/}$" vendor/librespeed.sha256
}

count=0
while IFS= read -r file; do
  [ -f "${file}" ] || continue
  count=$((count + 1))
  case "${file##*/}" in
    *.example) ;;
    *.tfstate | *.tfstate.* | *.tfplan | *.tfvars | *.tfvars.json) problem "${file}: Terraform state, plan or settings" ;;
    *.key | *.pem | *.p12 | *.pfx | id_rsa | id_ed25519) problem "${file}: key file" ;;
    .env | .env.*)
      case "${file}" in
        vendor/librespeed/*) is_vendored "${file}" || problem "${file}: settings file" ;;
        *) problem "${file}: settings file" ;;
      esac
      ;;
    credentials | .npmrc | .netrc) problem "${file}: credentials file" ;;
  esac
done < <(list_files)
[ "${count}" -gt 0 ] || {
  echo "ERROR: no files to check" >&2
  exit 1
}

# Private keys, AWS keys, and access tokens of GitHub and Slack.
readonly PATTERN='-----BEGIN [A-Z ]*PRIVATE KEY|(AKIA|ASIA)[0-9A-Z]{16}|(secret_access_key|SecretAccessKey|SECRET_ACCESS_KEY)["'"'"' ]*[=:]["'"'"' ]*[A-Za-z0-9/+]{40}|gh[pousr]_[A-Za-z0-9]{36}|xox[abpr]-[0-9A-Za-z-]{10,}'
while IFS= read -r match; do
  problem "${match}: looks like a key or token"
done < <(
  list_files | tr '\n' '\0' | xargs -0 grep -InE -e "${PATTERN}" /dev/null 2>/dev/null |
    cut -d : -f 1,2 || true
)

if [ "${problems}" -gt 0 ]; then
  echo "Secret scan: ${problems} findings" >&2
  exit 1
fi
echo "Secret scan: ${count} files checked, nothing found"
