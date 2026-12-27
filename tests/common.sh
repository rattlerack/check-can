# Copyright 2026 RattleRack contributors
# SPDX-License-Identifier: Apache-2.0

# What the tests share: the checks, GitHub's runner as a reader, and `run_tests`, which runs all tests or those named.
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."

fail() { printf '  %s\n' "$*" >&2; exit 1; }
same() { [ "$1" = "$2" ] || fail "$(printf 'want: %s\n  have: %s' "$2" "$1")"; }
has() { grep -qF -- "$2" <<<"$1" || fail "not there: $2"; }

# Reads the workflow commands of its input as GitHub's runner does, one JSON object each. A line that is no error command fails.
as_runner() {
  jq -cR '
    def data: gsub("%0D"; "\r") | gsub("%0A"; "\n") | gsub("%25"; "%");
    def property: gsub("%0D"; "\r") | gsub("%0A"; "\n") | gsub("%3A"; ":") | gsub("%2C"; ",") | gsub("%25"; "%");
    if startswith("::error ") | not then error("not an error command: \(.)") else . end
    | ltrimstr("::error ") | index("::") as $end
    | (.[:$end] | split(",") | map(index("=") as $i | {key: .[:$i], value: (.[$i + 1:] | property)}) | from_entries)
      + {message: (.[$end + 2:] | data)}'
}
place() { jq -r '"\(.file):\(.line)"'; }

run_tests() {
  local all name code failed=0
  all=$(compgen -A function test_ | sed 's/^test_//')
  for name in ${*:-$all}; do
    grep -qx -- "$name" <<<"$all" || { echo "no test is named $name" >&2; exit 2; }
    # Not in a condition: there bash would go on after a command that fails.
    set +e
    (set -e; "test_$name")
    code=$?
    set -e
    if [ $code = 0 ]; then echo "ok $name"; else echo "FAILED $name"; failed=1; fi
  done
  return $failed
}
