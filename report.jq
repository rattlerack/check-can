# Copyright 2026 RattleRack contributors
# SPDX-License-Identifier: Apache-2.0

# What a pull request shows of a failure of rack: the annotations at their lines, and the job's summary.
# The input is the last record that `rack --json` printed. Text in it may come from anybody's project,
# so none of it is trusted to be free of workflow commands or Markdown.

# The most errors that GitHub shows of one step.
def shown_errors: 10;

# Where rack's documentation says what a failure means and what to do about it.
def help_page:
  if . == "POLICY" then "https://rattlerack.com/docs/reference/registry#the-publication-policy"
  else "https://rattlerack.com/docs/how-to/troubleshoot" end;

# The most bytes of one step's summary, below GitHub's limit of 1 MiB.
def summary_bytes: 900000;

# A workflow command's message, and the value of one of its properties, as GitHub's runner reads them back.
def as_data: gsub("%"; "%25") | gsub("\r"; "%0D") | gsub("\n"; "%0A");
def as_property: as_data | gsub(":"; "%3A") | gsub(","; "%2C");

def error_of:
  if .type != "result" then error("rack printed no result")
  elif .ok then empty
  elif (.error.code | type) == "string" and (.error.message | type) == "string" then .error
  else error("rack printed a failure without a code and a message") end;

# A place in the repository, for a file that rack names from the project's folder. rack names a file
# outside the project by where it lies, and no line of the repository stands for that.
def placed($file; $line; $column; $folder):
  if $file == null or ($file | test("^(TOOLCHAIN|SANDBOX|CACHE|external)/|^/|(^|/)\\.\\.(/|$)")) then {}
  else {file: (if $folder == "." then $file else "\($folder)/\($file)" end), line: ($line // 1), column: $column} end;

def named($file; $line):
  if $file == null then null elif $line == null then $file else "\($file):\($line)" end;

def lines_of: map(select(. != null and . != "")) | join("\n");

# Each thing that failed, as {title, text} with the {file, line, column} it stands at, if it has one.
# rack names the file of this rule from the workspace's top, and every other from the can's folder.
# So no line stands for it: its text names the file.
def without_place: .rule == "unpublished";

def failed($folder):
  def of_goal($failure):
    {title: "A goal is not proved", text: ([$failure.message, .text] | lines_of), where: named($failure.file; .line // $failure.line)}
    + placed($failure.file; .line // $failure.line; null; $folder);
  def of_test:
    (if .file then {file, line, column} else {file: .declaredFile, line: .declaredLine, column: null} end) as $at
    | {title: "A test failed", text: (["\(.test): \(.reason)", (.message // .output)] | lines_of), where: named($at.file; $at.line)}
    + placed($at.file; $at.line; $at.column; $folder);
  def of_compiler:
    {title: "The compiler refuses this", text: ([.message, .text] | lines_of), where: named(.file; .line)}
    + placed(.file; .line; .column; $folder);
  . as $error
  | (.details // {}) as $details
  | if ($details.failures // []) == [] then
      [{title: $error.code, text: ([$error.message, $details.diagnostics] | lines_of), where: named($details.file; $details.line)}
       + (if $details | without_place then {} else placed($details.file; $details.line; null; $folder) end)]
    else
      [$details.failures[] | . as $failure
       | if .test then of_test elif (.goals // []) != [] then .goals[] | of_goal($failure) else of_compiler end]
    end;

# One line for each of the first errors.
def annotation:
  ([(if .file then "file=\(.file | as_property)", "line=\(.line)" else empty end),
    (if .file and .column then "col=\(.column)" else empty end),
    "title=\(.title | as_property)"] | join(",")) as $properties
  | "::error \($properties)::\(.text | as_data)";

def annotations($folder): error_of | failed($folder) | .[:shown_errors][] | annotation;

# Text in a block that nothing in the text can end.
def fenced:
  ([scan("`+") | length] | max // 0) as $longest
  | ("`" * ([3, $longest + 1] | max)) as $fence
  | "\($fence)text\n\(.)\n\($fence)\n";

def version($what): if test("^[0-9]+\\.[0-9]+\\.[0-9]+$") then . else error("\($what) is not a version") end;

# Which rack and toolchain gave the answer. `$base` is the toolchain of the default branch, "none" when it has no readable lock,
# "unknown" when it could not be read, and "" when this is the default branch.
def judged($rack; $toolchain; $base):
  "Checked with rack \($rack | version("rack")) and toolchain \($toolchain | version("the toolchain")).\n"
  + if $base == "" or $base == $toolchain then ""
    elif $base == "none" then "\n**The default branch has no `rack.lock` to compare the toolchain with.**\n"
    elif $base == "unknown" then "\nThe default branch could not be read, so its toolchain is not compared with this one.\n"
    else "\n**`rack.lock` here selects another toolchain than the default branch, which has \($base | version("the default branch's toolchain")).**\n" end;

def summary($folder; $rack; $toolchain; $base):
  judged($rack; $toolchain; $base) as $judged
  | if .type == "result" and .ok then "## rack: passed\n\n\($judged)"
    else
      error_of as $error
      | (($error.details // {}).failures // []) as $failures
      | ($error | failed($folder)) as $all
      # A failure that names nothing in the code is told once, with its code.
      | (if $failures == [] then "\($error.code)\n\($all[0] | [.where, .text] | lines_of)" else "\($error.code)\n\($error.message)" end) as $said
      | "## rack: failed\n\n\($judged)\n\($said | fenced)\n[What \($error.code | if test("^[A-Z_]+$") then "`\(.)`" else "this" end) means, and what to do](\($error.code | help_page))\n" as $head
      | reduce (if $failures == [] then empty else $all[] end) as $f ({text: $head, bytes: ($head | utf8bytelength), left: 0};
          ("\n### \($f.title | if test("^[A-Za-z_ ]+$") then . else "Failed" end)\n\n\([$f.where, $f.text] | lines_of | fenced)") as $part
          | ($part | utf8bytelength) as $size
          | if .left > 0 or .bytes + $size > summary_bytes then .left += 1
            else .text += $part | .bytes += $size end)
      | .text
        + (if .left > 0 then "\n\(.left) more did not fit here.\n" else "" end)
        + ([($error.details // {}).failures[]?.moreGoals // 0] | add // 0 | if . > 0 then "\n\(.) more goals are open, which rack's log has.\n" else "" end)
        + (($error.details // {}).moreFailures // null | if . then "\nrack found \(. | tostring | if test("^[0-9]+$") then . else error("moreFailures is not a number") end) more, which its log has.\n" else "" end)
    end;

# The steps of a command as lines, from all its records: when each starts and ends, and each further tenth of it.
def progress:
  foreach (inputs | select(.type == "step" or .type == "note" or .type == "warning")) as $r ({step: null, tenth: 0};
    (if $r.total then ($r.done * 10 / $r.total | floor) else 0 end) as $tenth
    | if $r.type != "step" then .line = "\($r.type): \($r.message)"
      elif $r.state != "running" then .line = "[\($r.index)/\($r.of)] \($r.step) \($r.state)" + (if $r.what then ": \($r.what)" else "" end)
      elif .step != $r.step then {step: $r.step, tenth: $tenth, line: "[\($r.index)/\($r.of)] \($r.step)"}
      elif $tenth > .tenth then {step, tenth: $tenth, line: "[\($r.index)/\($r.of)] \($r.step) \($r.done) of \($r.total)"}
      else .line = null end;
    .line // empty);
