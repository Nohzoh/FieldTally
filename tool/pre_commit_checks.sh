#!/usr/bin/env bash
# Runs the app's local CI checks — format, analyze, test — before a commit.
#
#   tool/pre_commit_checks.sh            run the checks now
#   tool/pre_commit_checks.sh --hook     as a Claude Code PreToolUse hook
#
# In hook mode it reads the tool call from stdin and acts only on a Bash
# command that runs `git commit`, and only when the working tree changes
# something under app/. A failure exits 2, which blocks the commit and hands
# the output to the agent; anything else exits 0.
#
# Without a Flutter SDK it says so and lets the commit through: CI runs the
# same checks, and a hook that cannot run is not a reason to stop work.

set -uo pipefail

root=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)

if [ "${1:-}" = --hook ]; then
  command=$(python3 -I -c '
import json, sys
try:
    call = json.load(sys.stdin)
except ValueError:
    sys.exit()
if call.get("tool_name") == "Bash":
    print(call.get("tool_input", {}).get("command", ""))
')
  # `git commit`, possibly after options such as -C <dir> or -c key=value.
  if ! printf '%s\n' "$command" |
    grep -Eq '(^|[;&|(]|[[:space:]])git([[:space:]]+-[^[:space:]]+([[:space:]]+[^-[:space:]][^[:space:]]*)?)*[[:space:]]+commit([[:space:]]|$)'; then
    exit 0
  fi
  # Staged and unstaged changes alike, since `commit -a` takes both.
  if ! git -C "$root" diff HEAD --name-only -- app | grep -q .; then
    exit 0
  fi
  hook=1
else
  hook=0
fi

say() { printf '%s\n' "$*" >&2; }

flutter=$(command -v flutter || true)
if [ -z "$flutter" ] && [ -x /home/claude/sdk/flutter/bin/flutter ]; then
  flutter=/home/claude/sdk/flutter/bin/flutter
fi
dart="$(dirname "${flutter:-.}")/dart"
if [ -z "$flutter" ] || [ ! -x "$dart" ]; then
  say "pre-commit checks skipped: no Flutter SDK on PATH or in /home/claude/sdk."
  say "CI will run them; CLAUDE.md says how to install the SDK here."
  exit 0
fi

cd "$root/app" || exit 0
log=$(mktemp)
trap 'rm -f "$log"' EXIT

run() {
  local name=$1
  shift
  say "pre-commit: $name"
  if ! "$@" >"$log" 2>&1; then
    say "pre-commit: $name failed — the commit was not made."
    tail -n 60 "$log" >&2
    exit $((hook ? 2 : 1))
  fi
}

# Before the formatter: without the package config it falls back to another
# language version and reformats files nobody touched.
run "flutter pub get" "$flutter" pub get
run "dart format" "$dart" format --output=none --set-exit-if-changed lib test tool
run "flutter analyze" "$flutter" analyze
run "flutter test" "$flutter" test --reporter=failures-only
say "pre-commit: format, analyze and test passed."
