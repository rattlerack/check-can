#!/usr/bin/env bash
# Copyright 2026 RattleRack contributors
# SPDX-License-Identifier: Apache-2.0

# What becomes of the archive that an earlier run kept, on a machine of GitHub's after install.sh: rack installs from a good one, and
# throws away one that somebody changed. It uses the real rack, removes the toolchain that demo's lock names, and downloads it again.
. "$(dirname "$0")/common.sh"
export FOLDER=demo FOR_REGISTRY=true DEFAULT_BRANCH=main
GITHUB_OUTPUT=$(mktemp); export GITHUB_OUTPUT
./check.sh plan
PLAN=$(jq -Rn '[inputs | capture("^(?<key>[^=]+)=(?<value>.*)$")] | from_entries' "$GITHUB_OUTPUT"); export PLAN
archive=$(jq -r .archive <<<"$PLAN") digest=$(jq -r .digest <<<"$PLAN") toolchain=$(jq -r .toolchain <<<"$PLAN")

digest_of() { sha256sum "$1" | cut -d' ' -f1; }
racks_archives() { find "$(dirname "$(dirname "$archive")")" -path "*/cas/sha256/$digest"; }
# As on the machine of a later run: only the kept archive is there.
next_machine() { racks_archives | xargs -r rm; if installed; then rack toolchain remove "$toolchain"; fi; }
installed() { rack --json toolchain list | tail -n 1 | jq -e --arg id "$toolchain" 'any(.result.installed[]; .id == $id)' >/dev/null; }
fetched() { ./check.sh fetch | tee /dev/stderr; }

test_a_good_archive_is_installed_and_a_changed_one_is_not() {
  local said place right=0
  ./check.sh fetch
  same "$(digest_of "$archive")" "$digest"

  next_machine
  said=$(fetched); has "$said" 'is not installed: installing it from the cache'

  next_machine
  chmod u+w "$archive"
  printf 'changed' | dd of="$archive" bs=1 seek=1000000 conv=notrunc status=none
  [ "$(digest_of "$archive")" != "$digest" ] || fail 'the archive was not changed'
  fetched >/dev/null
  for place in $(racks_archives); do if [ "$(digest_of "$place")" = "$digest" ]; then right=1; fi; done
  same $right 1
  installed || fail 'the toolchain is not installed'
}

run_tests "$@"
