#!/usr/bin/env bash
# Copyright 2026 RattleRack contributors
# SPDX-License-Identifier: Apache-2.0

# The steps of the action that run rack or read the project: `check.sh plan`, `check.sh fetch` and `check.sh check`.
set -euo pipefail
here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)

. "$here/shared.sh"

is_version() { [[ $1 =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]; }

# The toolchain that a lock names, from the lock on stdin.
toolchain_of() { jq -er '.toolchainId | strings' 2>/dev/null; }

# The toolchain of the default branch's lock at the folder `$1`, for the summary to compare: "none" when that branch has no readable
# lock, "unknown" when it cannot be read, and nothing when this run is the default branch's own. It never fails the check.
base_toolchain() {
  local toolchain
  # A scheduled run is always the default branch's.
  if [ "$GITHUB_EVENT_NAME" = schedule ] || [ "$GITHUB_REF" = "refs/heads/$DEFAULT_BRANCH" ]; then return; fi
  if [ -z "$DEFAULT_BRANCH" ] ||
    ! GIT_TERMINAL_PROMPT=0 timeout 60 git fetch -q --depth=1 --no-tags origin "refs/heads/$DEFAULT_BRANCH" >&2; then
    echo unknown
  elif toolchain=$(git show "FETCH_HEAD:./$1/rack.lock" 2>/dev/null | toolchain_of) && is_version "$toolchain"; then
    echo "$toolchain"
  else
    echo none
  fi
}

plan() {
  case $FOR_REGISTRY in true | false) ;; *) stop 'A wrong input' 'for-registry is true or false' ;; esac
  # Letters, digits and a few marks: the name goes into messages, outputs and a git path.
  [[ $FOLDER =~ ^[A-Za-z0-9._/-]+$ && $FOLDER != /* && /$FOLDER/ != */../* ]] ||
    stop 'A wrong input' "folder has to be a path in the repository, of letters, digits, '.', '_', '-' and '/'"
  local folder top above digest toolchain base='' how kind
  cd "$GITHUB_WORKSPACE"
  [ -d "$FOLDER" ] || stop 'A wrong input' "the repository has no folder $FOLDER. Does actions/checkout run before this action?"
  folder=$(realpath --relative-base="$PWD" "$FOLDER")
  [[ $folder != /* ]] || stop 'A wrong input' 'folder leads out of the repository'

  # The lock lies at the top of the workspace, when the project is in one.
  top=$folder
  while [ ! -f "$top/rack-workspace.toml" ] && [ "$top" != . ]; do
    above=$(dirname "$top")
    [ "$above" != "$top" ] || stop 'A wrong input' 'folder leads out of the repository'
    top=$above
  done
  [ -f "$top/rack-workspace.toml" ] || top=$folder

  [ -f "$folder/rack.toml" ] || [ -f "$folder/rack-workspace.toml" ] || stop 'No project' "$folder has no rack.toml"
  [ -f "$top/rack.lock" ] || stop 'No rack.lock' "$top has no rack.lock: run rack lock there and commit the file it writes"
  digest=$(jq -er '.toolchainArchiveSha256 | strings' "$top/rack.lock" 2>/dev/null) && toolchain=$(toolchain_of <"$top/rack.lock") &&
    [[ $digest =~ ^[0-9a-f]{64}$ ]] && is_version "$toolchain" ||
    stop 'A damaged rack.lock' "$top/rack.lock does not name a toolchain: run rack lock and commit the file it writes"

  # A library is prepared as for the registry. A program cannot be, nor can a whole workspace.
  how=verify
  if [ -f "$folder/rack.toml" ]; then
    kind=$(sed -nE "s/^[[:space:]]*kind[[:space:]]*=[[:space:]]*[\"'](bin|lib)[\"'][[:space:]]*(#.*)?\$/\1/p" "$folder/rack.toml")
    case $kind in
      lib) [ "$FOR_REGISTRY" = false ] || how=prepare ;;
      bin) ;;
      *) stop 'An unreadable rack.toml' "$folder/rack.toml has no line that says kind = \"lib\" or kind = \"bin\"" ;;
    esac
  fi

  base=$(base_toolchain "$top")

  printf '%s\n' "folder=$folder" "top=$top" "how=$how" "digest=$digest" "toolchain=$toolchain" "base=$base" \
    "archive=${XDG_CACHE_HOME:-$HOME/.cache}/check-can/$digest" >>"$GITHUB_OUTPUT"
}

planned() { jq -er --arg name "$1" '.[$name] | strings' <<<"$PLAN"; }

# Runs a command of rack, tells its steps, and reports it when it fails. The files that it names lie below the folder `$1`.
run_rack() {
  local below=$1 records status=0 token answer
  shift
  records=$(mktemp -p "$RUNNER_TEMP")
  # What rack passes on of the project may look like a command to GitHub's runner, which takes none until it reads the token.
  token=$(cat /proc/sys/kernel/random/uuid)
  echo "::stop-commands::$token"
  set +e
  (cd "$GITHUB_WORKSPACE/$(planned folder)" && rack --json "$@") | tee "$records" | jq --unbuffered -rn -L "$here" 'include "report"; progress'
  status=${PIPESTATUS[0]}
  set -e
  echo "::$token::"
  answer=$(tail -n 1 "$records")
  rm "$records"
  if [ "$status" = 0 ] && jq -e '.type == "result" and .ok' <<<"$answer" >/dev/null 2>&1; then return; fi
  jq -e '.type == "result" and .ok == false' <<<"$answer" >/dev/null 2>&1 ||
    stop 'rack gave no answer' "rack $1 ended with status $status and no answer: the machine may have run out of memory"
  jq -r -L "$here" --arg below "$below" 'include "report"; annotations($below)' <<<"$answer"
  summarize "$below" <<<"$answer"
  [ "$status" != 0 ] || status=1
  exit "$status"
}

# Where rack keeps the archive that is kept at `$1`. The newest rack is installed, whichever that is, and its cache is `rack` or, before
# that, `rattlerack`; no rack says which. So the archive is kept between runs at a place of the action's own, which stays the same.
racks_places() {
  local cache digest
  digest=$(basename "$1")
  cache=$(dirname "$(dirname "$1")")
  printf '%s\n' "$cache/rack/cas/sha256/$digest" "$cache/rattlerack/cas/sha256/$digest"
}

# Installs the toolchain, from the archive that an earlier run kept if there is one. An archive that rack had to download is put where it
# is kept, and `new=true` says so.
fetch() {
  local archive place places
  archive=$(planned archive)
  mapfile -t places < <(racks_places "$archive")
  if [ -f "$archive" ]; then
    for place in "${places[@]}"; do
      # rack takes its folders only when they are the user's alone.
      (umask 077 && mkdir -p "$(dirname "$place")")
      [ -e "$place" ] || ln "$archive" "$place"
    done
    run_rack "$(planned top)" fetch
    return
  fi
  run_rack "$(planned top)" fetch
  for place in "${places[@]}"; do
    [ -f "$place" ] || continue
    mkdir -p "$(dirname "$archive")"
    ln "$place" "$archive"
    echo new=true >>"$GITHUB_OUTPUT"
    return
  done
  echo "::warning title=The toolchain is not kept::rack keeps the toolchain's archive where this action does not look, so each run downloads it. A newer release of the action may know the place"
}

summarize() {
  local rack
  rack=$(rack --version)
  jq -r -L "$here" --arg below "$1" --arg rack "${rack#rack }" --arg toolchain "$(planned toolchain)" --arg base "$(planned base)" \
    'include "report"; summary($below; $rack; $toolchain; $base)' >>"$GITHUB_STEP_SUMMARY"
}

check() {
  local folder top out
  folder=$(planned folder) top=$(planned top)
  if [ "$(planned how)" = prepare ]; then
    out=$(mktemp -d -p "$RUNNER_TEMP")
    # A library is prepared by itself, so rack names its files from its own folder.
    run_rack "$folder" can prepare --out "$out"
    rm -r "$out"
  else
    run_rack "$top" verify
    run_rack "$top" test
  fi
  summarize "$folder" <<<'{"type":"result","ok":true,"result":{}}'
}

case ${1:-} in
  plan) plan ;;
  fetch) fetch ;;
  check) check ;;
  *) echo "usage: check.sh plan | fetch | check" >&2; exit 2 ;;
esac
