# Copyright 2026 RattleRack contributors
# SPDX-License-Identifier: Apache-2.0

# What the action's scripts share.

# Ends the step with a failure of the action's own: an error in the pull request, and the same in the summary. Its text is ours, with
# nothing of the project's.
stop() { # TITLE WHAT
  printf '::error title=%s::%s\n' "$1" "$2"
  printf '## rack: failed\n\n%s: %s\n' "$1" "$2" >>"$GITHUB_STEP_SUMMARY"
  exit 1
}
