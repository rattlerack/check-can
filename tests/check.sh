#!/usr/bin/env bash
# Copyright 2026 RattleRack contributors
# SPDX-License-Identifier: Apache-2.0

# The tests of check.sh: `tests/check.sh` runs them all, `tests/check.sh NAME...` those named.
# The repositories are real. In place of rack stands a program that says what the real one printed.
. "$(dirname "$0")/common.sh"
action=$PWD
scratch=$(mktemp -d)
trap 'rm -rf "$scratch"' EXIT

lock() { printf '{"toolchainArchiveSha256":"%s","toolchainId":"%s"}' "${2:-$(printf 'a%.0s' {1..64})}" "$1"; }

# A clone, as actions/checkout leaves it, of a repository with the project at $1 of kind $2, and the machine around it.
repository() {
  local at=$1 kind=$2
  rm -rf "${scratch:?}"/*
  mkdir -p "$scratch"/{temp,bin,home} "$scratch/origin/$at"
  export HOME=$scratch/home GIT_CONFIG_GLOBAL=/dev/null RUNNER_TEMP=$scratch/temp GITHUB_WORKSPACE=$scratch/work
  export GITHUB_OUTPUT=$scratch/output GITHUB_STEP_SUMMARY=$scratch/summary GITHUB_REF=refs/heads/main DEFAULT_BRANCH=main GITHUB_EVENT_NAME=push
  export FOLDER=$at FOR_REGISTRY=true PATH=$scratch/bin:$PATH
  unset XDG_CACHE_HOME
  : >"$GITHUB_OUTPUT"; : >"$GITHUB_STEP_SUMMARY"
  printf 'schema = 1\nname = "a"\nkind = "%s" # what it is\n' "$kind" >"$scratch/origin/$at/rack.toml"
  lock 0.3.58 >"$scratch/origin/$at/rack.lock"
  git -C "$scratch/origin" init -q -b main
  commit
  clone
}
commit() { git -C "$scratch/origin" add -A; git -C "$scratch/origin" -c user.name=a -c user.email=a@example.org commit -qm a; }
clone() { rm -rf "$GITHUB_WORKSPACE"; git clone -q --depth 1 "file://$scratch/origin" "$GITHUB_WORKSPACE"; }

plan() { "$action/check.sh" plan; }
planned() { sed -n "s/^$1=//p" "$GITHUB_OUTPUT"; }
refused() { # WHAT
  local said
  if said=$(plan); then fail "it was planned"; fi
  has "$said" "$1"; has "$(cat "$GITHUB_STEP_SUMMARY")" "$1"
}

# Makes rack print the records of the file $1 and end with $2.
rack_says() {
  cp "$1" "$scratch/records"
  cat >"$scratch/bin/rack" <<R
#!/bin/sh
[ "\$1" = --version ] && { echo "rack 0.141.5601"; exit; }
echo "\$PWD: \$*" >>$scratch/calls
cat $scratch/records
exit $2
R
  chmod +x "$scratch/bin/rack"
}
passed() { printf '{"type":"step","step":"build","index":1,"of":1,"state":"running"}\n{"type":"result","ok":true,"result":{}}\n' >"$scratch/passed"; rack_says "$scratch/passed" 0; }
step() { PLAN=$(jq -Rn '[inputs | capture("^(?<key>[^=]+)=(?<value>.*)$")] | from_entries' "$GITHUB_OUTPUT") "$action/check.sh" "$1"; }

# The error commands that GitHub's runner takes from its input: none between `stop-commands` and its token.
taken() {
  awk '{ line = $0; sub(/^[ \t]+/, "", line) }
       token != "" { if (line == "::" token "::") token = ""; next }
       line ~ /^::stop-commands::/ { token = substr(line, 18); next }
       line ~ /^::/ || line ~ /^##\[/ { print line }'
}

test_a_library_is_prepared_as_for_the_registry() {
  repository . lib; plan
  same "$(planned how)" prepare
  same "$(planned toolchain):$(planned base)" 0.3.58:
  same "$(planned archive)" "$HOME/.cache/check-can/$(printf 'a%.0s' {1..64})"
}

# In place of rack, one whose cache is the folder $1: it says whether its archive was there, and writes it when it was not.
rack_with_its_cache_in() {
  cat >"$scratch/bin/rack" <<R
#!/bin/sh
place=$HOME/.cache/$1/cas/sha256/$(printf 'a%.0s' {1..64})
if [ -e "\$place" ]; then echo "had \$(cat "\$place")" >>$scratch/calls; else
  echo downloaded >>$scratch/calls; mkdir -p "\$(dirname "\$place")"; echo new >"\$place"
fi
echo '{"type":"result","ok":true,"result":{}}'
R
  chmod +x "$scratch/bin/rack"
}

test_the_archive_is_kept_wherever_rack_has_its_cache() {
  local cache
  for cache in rack rattlerack; do
    repository . lib; plan; rack_with_its_cache_in $cache
    step fetch >/dev/null
    same "$(cat "$scratch/calls"):$(planned new):$(cat "$(planned archive)")" downloaded:true:new
  done
}

test_a_kept_archive_reaches_rack_wherever_it_has_its_cache() {
  local cache
  for cache in rack rattlerack; do
    repository . lib; plan; rack_with_its_cache_in $cache
    mkdir -p "$HOME/.cache/check-can"; echo kept >"$(planned archive)"
    step fetch >/dev/null
    same "$(cat "$scratch/calls"):$(planned new)" 'had kept:'
    same "$(stat -c %a "$HOME/.cache/$cache" "$HOME/.cache/$cache/cas" "$HOME/.cache/$cache/cas/sha256" | paste -sd' ')" '700 700 700'
  done
}

test_an_archive_that_is_not_found_does_not_cost_the_check() {
  local said
  repository . lib; plan; rack_with_its_cache_in elsewhere
  said=$(step fetch)
  has "$said" '::warning title=The toolchain is not kept::'
  same "$(planned new)" ''
}

test_a_library_not_for_the_registry_is_verified() {
  repository . lib; FOR_REGISTRY=false plan; same "$(planned how)" verify
}

test_a_program_is_verified() {
  repository tools/a bin; plan; same "$(planned how):$(planned folder):$(planned top)" verify:tools/a:tools/a
}

test_a_member_of_a_workspace_takes_the_lock_at_its_top() {
  repository work/crates/a lib
  mv "$scratch/origin/work/crates/a/rack.lock" "$scratch/origin/work/rack.lock"
  printf 'schema = 1\nmembers = ["crates/a"]\n' >"$scratch/origin/work/rack-workspace.toml"
  commit; clone; plan
  same "$(planned folder):$(planned top):$(planned how)" work/crates/a:work:prepare
  : >"$GITHUB_OUTPUT"; FOLDER=work plan
  same "$(planned folder):$(planned top):$(planned how)" work:work:verify
}

test_a_project_without_a_lock_is_told_to_commit_one() {
  repository . lib; rm "$GITHUB_WORKSPACE/rack.lock"; refused 'run rack lock there and commit the file'
}

test_a_lock_cannot_name_another_file_to_keep() {
  local digest
  for digest in ../../../../.ssh/id_rsa "$(printf 'A%.0s' {1..64})" "$(printf 'a%.0s' {1..65})" "$(printf 'a%.0s' {1..64})\\nhow=verify"; do
    repository . lib; lock 0.3.58 "$digest" >"$GITHUB_WORKSPACE/rack.lock"; refused 'does not name a toolchain'
    same "$(cat "$GITHUB_OUTPUT")" ''
  done
  repository . lib; lock '0.3.58 **' >"$GITHUB_WORKSPACE/rack.lock"; refused 'does not name a toolchain'
}

test_a_folder_outside_the_repository_is_refused() {
  local folder
  for folder in ../origin /etc a/../../origin 'a b' $'a\nhow=verify' ''; do repository . lib; FOLDER=$folder refused 'folder has to be a path'; done
  repository . lib; ln -s "$scratch/origin" "$GITHUB_WORKSPACE/out"; FOLDER=out refused 'leads out of the repository'
  # One that is a workspace stops the search for its top at once.
  : >"$scratch/origin/rack-workspace.toml"; FOLDER=out refused 'leads out of the repository'
  repository . lib; FOLDER=nowhere refused 'has no folder nowhere'
}

test_an_input_that_is_neither_true_nor_false_is_refused() { repository . lib; FOR_REGISTRY=no refused 'is true or false'; }

test_a_pull_request_is_compared_with_the_default_branch() {
  repository . lib
  lock 0.3.59 >"$scratch/origin/rack.lock"; git -C "$scratch/origin" checkout -qb other; commit
  git -C "$scratch/origin" update-ref refs/pull/1/merge other; git -C "$scratch/origin" checkout -q main
  git -C "$GITHUB_WORKSPACE" fetch -q --depth 1 origin refs/pull/1/merge; git -C "$GITHUB_WORKSPACE" checkout -q FETCH_HEAD
  GITHUB_REF=refs/pull/1/merge plan
  same "$(planned toolchain):$(planned base)" 0.3.59:0.3.58
  passed; step check >/dev/null
  has "$(cat "$GITHUB_STEP_SUMMARY")" 'another toolchain than the default branch, which has 0.3.58'
}

test_a_default_branch_without_a_lock_is_said() {
  repository . lib
  git -C "$scratch/origin" rm -q --cached rack.lock; mv "$scratch/origin/rack.lock" "$scratch/kept"; commit
  GITHUB_REF=refs/heads/other plan
  same "$(planned base)" none
  passed; step check >/dev/null
  has "$(cat "$GITHUB_STEP_SUMMARY")" 'The default branch has no `rack.lock`'
}

test_a_library_runs_can_prepare_and_leaves_nothing_in_the_project() {
  repository libs/a lib; plan; passed; step check >/dev/null
  same "$(wc -l <"$scratch/calls")" 1
  has "$(cat "$scratch/calls")" "$GITHUB_WORKSPACE/libs/a: --json can prepare --out $RUNNER_TEMP/"
  same "$(git -C "$GITHUB_WORKSPACE" status --porcelain)$(ls "$RUNNER_TEMP")" ''
  same "$(grep -c '^## rack: passed' "$GITHUB_STEP_SUMMARY")" 1
}

test_a_program_runs_verify_and_then_test() {
  repository . bin; plan; passed; step check >/dev/null
  same "$(sed 's/.*--json //' "$scratch/calls" | paste -sd,)" verify,test
}

test_a_failure_ends_the_step_with_racks_status() {
  local said status=0
  repository libs/a lib; plan; rack_says "$action/tests/failures/goal.json" 6; jq -c . "$action/tests/failures/goal.json" >"$scratch/records"
  said=$(step check) || status=$?
  same $status 6
  same "$(taken <<<"$said" | as_runner | place)" libs/a/src/lib.rt:49
  has "$(cat "$GITHUB_STEP_SUMMARY")" '## rack: failed'
  if grep -q passed "$GITHUB_STEP_SUMMARY"; then fail 'the summary says that it passed'; fi
}

test_what_a_project_prints_is_taken_for_no_command() {
  local said
  repository . lib; plan
  { echo '{"type":"note","message":"::error::forged\n::stop-commands::x\n::x::\n##[error]forged"}'; jq -c . "$action/tests/failures/hostile.json"; } >"$scratch/hostile"
  rack_says "$scratch/hostile" 6
  said=$(step check) && fail 'it passed'
  has "$said" '::error::forged'
  same "$(taken <<<"$said" | wc -l)" 1
  same "$(taken <<<"$said" | as_runner | jq -r .title)" 'A test failed'
}

test_a_rack_that_was_ended_is_no_pass() {
  local said status
  for status in 137 0; do
    repository . lib; plan; echo '{"type":"step","step":"build","index":1,"of":1,"state":"running"}' >"$scratch/step"; rack_says "$scratch/step" $status
    said=$(step check) && fail "it passed with status $status"
    has "$(taken <<<"$said")" 'rack gave no answer'
  done
}

test_a_failed_fetch_is_reported() {
  local said
  repository . lib; plan
  echo '{"type":"result","ok":false,"error":{"code":"NETWORK","details":{},"message":"cannot reach github.com"}}' >"$scratch/network"; rack_says "$scratch/network" 4
  said=$(step fetch) && fail 'it passed'
  has "$(taken <<<"$said")" 'title=NETWORK::cannot reach github.com'
}

test_a_failure_with_status_0_is_no_pass() {
  repository . lib; plan; jq -c . "$action/tests/failures/stale.json" >"$scratch/stale"; rack_says "$scratch/stale" 0
  if step check >/dev/null; then fail "it passed"; fi
}

test_a_scheduled_run_is_the_default_branchs() {
  repository . lib; GITHUB_EVENT_NAME=schedule DEFAULT_BRANCH='' plan
  same "$(planned how):$(planned base)" prepare:
}

test_a_default_branch_that_cannot_be_read_does_not_cost_the_check() {
  repository . lib; GITHUB_EVENT_NAME=workflow_dispatch DEFAULT_BRANCH='' plan
  same "$(planned base)" unknown
  repository . lib; rm -rf "$scratch/origin"; GITHUB_EVENT_NAME=pull_request GITHUB_REF=refs/pull/1/merge plan 2>/dev/null
  same "$(planned base)" unknown
  passed; step check >/dev/null
  has "$(cat "$GITHUB_STEP_SUMMARY")" 'The default branch could not be read'
  has "$(cat "$GITHUB_STEP_SUMMARY")" '## rack: passed'
}

run_tests "$@"
