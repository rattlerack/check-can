#!/usr/bin/env bash
# Copyright 2026 RattleRack contributors
# SPDX-License-Identifier: Apache-2.0

# The tests of report.jq: `tests/report.sh` runs them all, `tests/report.sh NAME...` those named.
# tests/failures/ holds what `rack --json` printed last for real projects.
. "$(dirname "$0")/common.sh"

report() { # FAILURE FILTER
  jq -r -L . "include \"report\"; $2" "$1"
}
annotations() { report "tests/failures/$1.json" "annotations(\"${2:-.}\")"; }
summary() { report "tests/failures/$1.json" "summary(\"${2:-.}\"; \"0.141.5601\"; \"0.3.58\"; \"${3:-}\")"; }

# The lines of a summary outside its blocks of text, by CommonMark: a block ends at a fence as long as the one that began it.
outside_blocks() {
  awk '{ if (match($0, /^`+/) && RLENGTH >= 3) { n = RLENGTH
           if (!open) { open = n; next }
           if (n >= open && $0 ~ /^`+ *$/) { open = 0; next } }
         if (!open) print }
       END { if (open) print "A BLOCK IS LEFT OPEN" }'
}

test_a_goal_is_shown_at_its_own_line() {
  local shown; shown=$(annotations goal | as_runner)
  same "$(place <<<"$shown")" "$(jq -r '.error.details.failures[] | .file as $f | .goals[] | "\($f):\(.line)"' tests/failures/goal.json)"
  same "$(jq -r .title <<<"$shown" | sort -u)" "A goal is not proved"
  has "$(jq -r .message <<<"$shown")" "$(jq -r '.error.details.failures[0].goals[0].text' tests/failures/goal.json)"
}

test_a_refused_contract_is_shown_where_the_compiler_says() {
  local shown; shown=$(annotations refused | as_runner)
  same "$(jq -r '"\(.file):\(.line):\(.col)"' <<<"$shown")" "$(jq -r '.error.details.failures[] | "\(.file):\(.line):\(.column)"' tests/failures/refused.json)"
  has "$shown" "no_such_name"
}

test_a_failed_test_is_shown_where_it_is_declared() {
  local shown; shown=$(annotations failing | as_runner)
  same "$(place <<<"$shown")" "$(jq -r '.error.details.failures[] | "\(.declaredFile):\(.declaredLine)"' tests/failures/failing.json)"
  has "$shown" "hexbite::encodes_lowercase_two_digits_a_byte: panicked"
}

test_text_of_a_project_makes_no_workflow_command() {
  local lines shown; lines=$(annotations hostile)
  same "$(wc -l <<<"$lines")" 1
  shown=$(as_runner <<<"$lines")
  same "$(jq -r .title <<<"$shown")" "A test failed"
  for said in '::error file=README.md,line=1::forged by a test' '##[error]forged too' '100% of it: a, b%0A::warning::decoded'; do
    has "$(jq -r .message <<<"$shown")" "$said"
  done
}

test_text_of_a_project_stays_in_its_block_of_the_summary() {
  local text rest; text=$(summary hostile); rest=$(outside_blocks <<<"$text")
  has "$text" '# Every proof checked'
  for said in 'Every proof checked' octocat '<img' forged 'LEFT OPEN'; do
    if grep -qF -- "$said" <<<"$rest"; then fail "outside a block: $said"; fi
  done
  has "$rest" '## rack: failed'
}

test_a_file_name_cannot_add_a_property() {
  local shown; shown=$(jq '.error.details.failures[0].file = "src/a,line=1::b%2C.rt"' tests/failures/refused.json |
    jq -r -L . 'include "report"; annotations(".")' | as_runner)
  same "$(jq -r .file <<<"$shown")" 'src/a,line=1::b%2C.rt'
  same "$(jq -r .line <<<"$shown")" "$(jq -r '.error.details.failures[0].line' tests/failures/refused.json)"
}

test_a_broken_rule_is_shown_at_its_line() {
  local shown; shown=$(annotations foreign | as_runner)
  same "$(place <<<"$shown")" src/lib.rt:10
  same "$(jq -r .title <<<"$shown")" POLICY
}

test_a_stale_lock_is_shown_without_a_line() {
  local shown; shown=$(annotations stale | as_runner)
  same "$(jq -r '.title + " " + (has("file") | tostring)' <<<"$shown")" "STALE_LOCK false"
  has "$shown" "$(jq -r .error.message tests/failures/stale.json)"
}

test_a_failure_without_a_line_says_what_to_do_in_the_summary() {
  local name text
  for name in license nolicense generated nolock stale; do
    text=$(summary "$name")
    has "$text" "$(jq -r .error.code "tests/failures/$name.json")"
    same "$(grep -cF -- "$(jq -r .error.message "tests/failures/$name.json")" <<<"$text")" 1
    has "$(outside_blocks <<<"$text")" '](https://rattlerack.com/docs/'
  done
  has "$(summary nolock)" 'run `rack lock`'
  has "$(summary license)" 'https://rattlerack.com/docs/reference/registry#the-publication-policy'
  has "$(summary generated)" 'https://rattlerack.com/docs/how-to/troubleshoot'
}

test_a_file_is_named_from_the_repository() {
  same "$(annotations foreign cans/hexbite | as_runner | place)" cans/hexbite/src/lib.rt:10
  same "$(annotations refused cans/hexbite | as_runner | jq -r .file)" cans/hexbite/src/lib.rt
}

test_a_file_outside_the_project_has_no_line() {
  local file
  for file in TOOLCHAIN/library/core/lib.rt SANDBOX/x.rt external/can.strike+/src/lib.rt /etc/passwd ../x.rt; do
    same "$(jq --arg f "$file" '.error.details.failures[0].file = $f' tests/failures/refused.json |
      jq -r -L . 'include "report"; annotations(".")' | as_runner | jq 'has("file")')" false
  done
}

test_ten_errors_are_shown_and_the_summary_has_all() {
  local many; many=$(jq '.error.details.failures[0] as $f | .error.details.failures = [range(17) | . as $i | $f | .line = $i + 1]' tests/failures/refused.json)
  same "$(jq -r -L . 'include "report"; annotations(".")' <<<"$many" | as_runner | jq -r .line | paste -sd' ')" '1 2 3 4 5 6 7 8 9 10'
  same "$(jq -r -L . 'include "report"; summary("."; "0.141.5601"; "0.3.58"; "")' <<<"$many" | grep -c '^src/lib.rt:')" 17
}

test_a_summary_stays_below_the_limit_and_says_what_it_left_out() {
  local text; text=$(jq '.error.details.failures[0] as $f | .error.details.failures = [range(20) | $f | .text = ("é" * 40000)] | .error.details.moreFailures = "3"' tests/failures/refused.json |
    jq -r -L . 'include "report"; summary("."; "0.141.5601"; "0.3.58"; "")')
  [ "$(wc -c <<<"$text")" -lt 1000000 ] || fail "the summary has $(wc -c <<<"$text") bytes"
  same "$(($(grep -c '^### ' <<<"$text") + $(sed -n 's/ more did not fit here\.$//p' <<<"$text")))" 20
  has "$text" 'rack found 3 more'
}

test_the_summary_names_rack_and_the_toolchain() {
  local passed='{"type":"result","ok":true,"result":{}}'
  has "$(summary goal)" 'Checked with rack 0.141.5601 and toolchain 0.3.58.'
  same "$(jq -r -L . 'include "report"; annotations("."), summary("."; "0.141.5601"; "0.3.58"; "0.3.58")' <<<"$passed")" \
    "$(printf '## rack: passed\n\nChecked with rack 0.141.5601 and toolchain 0.3.58.\n')"
}

test_the_summary_says_when_the_toolchain_is_not_the_default_branchs() {
  has "$(summary goal . 0.3.57)" 'another toolchain than the default branch, which has 0.3.57'
  if grep -q 'another toolchain' <<<"$(summary goal . 0.3.58)$(summary goal)"; then fail 'it says so of the same toolchain'; fi
  if summary goal . '0.3.57 **' 2>/dev/null; then fail 'a version that is none was taken'; fi
}

test_output_without_a_result_fails() {
  if jq -r -L . 'include "report"; annotations(".")' <<<'{"type":"step","step":"build"}' 2>/dev/null; then fail 'a step was taken for a result'; fi
}

test_a_file_that_rack_names_from_the_workspaces_top_has_no_line() {
  local shown
  shown=$(jq '.error.details = {rule: "unpublished", file: "crates/a/rack.toml", members: "b"}' tests/failures/foreign.json |
    jq -r -L . 'include "report"; annotations("crates/a")' | as_runner)
  same "$(jq 'has("file")' <<<"$shown")" false
}

run_tests "$@"
