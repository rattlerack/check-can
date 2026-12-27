#!/usr/bin/env bash
# Copyright 2026 RattleRack contributors
# SPDX-License-Identifier: Apache-2.0

# The tests of what install.sh decides: `tests/install.sh` runs them all, `tests/install.sh NAME...` those named.
# Nothing is installed: in place of every program that would change the machine stands one that notes what it was asked.
. "$(dirname "$0")/common.sh"
action=$PWD
scratch=$(mktemp -d)
trap 'rm -rf "$scratch"' EXIT

stand_in() { printf '#!/bin/bash\n%s\n' "$2" >"$scratch/bin/$1"; chmod +x "$scratch/bin/$1"; }

# A machine whose bubblewrap makes a sandbox when `$1`, a condition of the shell, holds.
machine() {
  rm -rf "${scratch:?}"/*; mkdir "$scratch/bin"; : >"$scratch/calls"
  export PATH=$scratch/bin:$PATH GITHUB_ENV=$scratch/env GITHUB_STEP_SUMMARY=$scratch/summary CPUINFO=$scratch/cpuinfo
  : >"$GITHUB_ENV"; : >"$GITHUB_STEP_SUMMARY"; echo 'flags : fpu avx2 sse' >"$CPUINFO"
  stand_in sudo "echo \"\$*\" >>$scratch/calls; [ \"\$1\" != tee ] || cat >/dev/null"
  stand_in curl "echo \"curl \$*\" >>$scratch/calls"
  stand_in systemctl "echo \"\$*\" >>$scratch/calls"
  stand_in uname 'echo Linux x86_64'
  stand_in bwrap "$1"
}
install() { "$action/install.sh" 2>&1; }
refused() { # WHAT
  local said
  if said=$(install); then fail 'it was installed'; fi
  has "$said" "$1"; has "$(cat "$GITHUB_STEP_SUMMARY")" "$1"
}
loaded="grep -q '^apparmor_parser -r' $scratch/calls"

test_a_machine_that_can_make_a_sandbox_is_left_as_it_is() {
  machine 'exit 0'; install >/dev/null
  if grep -q apparmor "$scratch/calls"; then fail "$(cat "$scratch/calls")"; fi
  has "$(cat "$scratch/calls")" 'apt-get install -q -y --no-install-recommends rack'
  same "$(cat "$GITHUB_ENV")" "XDG_RUNTIME_DIR=/run/user/$(id -u)"
}

test_a_profile_is_loaded_where_none_allows_bubblewrap() {
  machine "$loaded"; install >/dev/null
  same "$(grep -c '^apparmor_parser' "$scratch/calls")" 1
  same "$(cat "$GITHUB_STEP_SUMMARY")" ''
}

test_a_machine_that_makes_no_sandbox_at_all_is_refused() {
  machine 'exit 1'; refused 'bubblewrap cannot make a sandbox on this machine'
  if grep -q 'user@' "$scratch/calls"; then fail 'it went on'; fi
}

test_a_machine_that_cannot_run_the_toolchain_is_refused_before_anything_is_changed() {
  machine 'exit 0'; echo 'flags : fpu avx sse' >"$CPUINFO"; refused 'has no AVX2'; same "$(cat "$scratch/calls")" ''
  machine 'exit 0'; stand_in uname 'echo Linux aarch64'; refused 'on x86-64 only'; same "$(cat "$scratch/calls")" ''
}

test_a_machine_without_a_session_or_a_package_is_refused() {
  machine 'exit 0'; stand_in systemctl 'exit 1'; refused 'no systemd session'
  machine 'exit 0'; stand_in curl 'exit 22'; refused 'does not give the key'
  machine 'exit 0'; stand_in sudo '[ "$1" != apt-get ]'; refused 'apt could not install it'
}

run_tests "$@"
