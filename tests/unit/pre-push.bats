#!/usr/bin/env bats
# scripts/git-hooks/pre-push, with real pushes to a repository in a folder.
bats_require_minimum_version 1.5.0

setup() {
  export HOME="${BATS_TEST_TMPDIR}"
  git config --global user.name Test
  git config --global user.email test@site.test
  git config --global init.defaultBranch main
  git init --quiet --bare "${BATS_TEST_TMPDIR}/remote"
  git -C "${BATS_TEST_TMPDIR}/remote" config receive.denyDeleteCurrent ignore
  git init --quiet "${BATS_TEST_TMPDIR}/work"
  cd "${BATS_TEST_TMPDIR}/work" || return 1
  git remote add origin "${BATS_TEST_TMPDIR}/remote"
  git config core.hooksPath /project/scripts/git-hooks
  echo reports/ >.gitignore
  git add .
  git commit --quiet --message first
  mkdir reports
}

passed_for() {
  printf 'COMMIT=%s\nSTATE=%s\n' "$1" "${2:-committed}" >reports/checked.env
}

on_remote() {
  git ls-remote origin "refs/heads/$1" | cut -f 1
}

@test "a checked commit can be pushed to main" {
  passed_for "$(git rev-parse HEAD)"
  git push --quiet origin main
  [ "$(on_remote main)" = "$(git rev-parse HEAD)" ]
}

@test "main is refused without a result" {
  run git push origin main
  [ "${status}" -ne 0 ]
  [[ "${output}" == *"checks have not passed for commit $(git rev-parse HEAD)"* ]]
  [ -z "$(on_remote main)" ]
}

@test "main is refused if the result is for another commit" {
  passed_for "$(git rev-parse HEAD)"
  git commit --quiet --allow-empty --message second
  run git push origin main
  [ "${status}" -ne 0 ]
  [ -z "$(on_remote main)" ]
}

@test "main is refused if the checks ran with uncommitted changes" {
  passed_for "$(git rev-parse HEAD)" uncommitted
  run git push origin main
  [ "${status}" -ne 0 ]
  [ -z "$(on_remote main)" ]
}

@test "another local branch cannot be pushed to main around the check" {
  git switch --quiet --create other
  run git push origin other:main
  [ "${status}" -ne 0 ]
  [ -z "$(on_remote main)" ]
}

@test "other branches can be pushed without a result" {
  git push --quiet origin main:refs/heads/draft
  [ "$(on_remote draft)" = "$(git rev-parse HEAD)" ]
}

@test "main cannot be deleted" {
  passed_for "$(git rev-parse HEAD)"
  git push --quiet origin main
  run git push origin :main
  [ "${status}" -ne 0 ]
  [[ "${output}" == *"would delete main"* ]]
  [ -n "$(on_remote main)" ]
}
