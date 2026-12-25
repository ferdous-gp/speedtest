# shellcheck shell=bash
# Stand-ins for outside commands. Loaded by the *.bats files.
#
# Every test starts with aws, docker, curl, dnf, systemctl and ssh commands that
# refuse to work. A test replaces only what it needs, so nothing can reach a real
# service by accident.

refuse_outside_commands() {
  STAND_INS="${BATS_TEST_TMPDIR}/bin"
  CALLS="${BATS_TEST_TMPDIR}/calls"
  export CALLS
  mkdir -p "${STAND_INS}"
  : >"${CALLS}"
  local name
  for name in aws docker curl dnf systemctl ssh; do
    # The variables belong to the stand-in, not to this file.
    # shellcheck disable=SC2016
    stand_in "${name}" 'echo "unexpected call" >&2; exit 97'
  done
  PATH="${STAND_INS}:${PATH}"
}

# stand_in <command> <script>: each call is written to $CALLS first.
stand_in() {
  # The variables belong to the stand-in, not to this file.
  # shellcheck disable=SC2016
  printf '#!/usr/bin/env bash\necho "%s $*" >>"${CALLS}"\n%s\n' "$1" "$2" >"${STAND_INS}/$1"
  chmod +x "${STAND_INS}/$1"
}

called() {
  grep -qE -- "$1" "${CALLS}"
}

# bats does not notice a failing `! called ...` in the middle of a test.
not_called() {
  if called "$1"; then
    echo "unexpected call matching: $1"
    cat "${CALLS}"
    return 1
  fi
}

count_calls() {
  grep -cE -- "$1" "${CALLS}" || true
}
