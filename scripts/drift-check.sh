#!/bin/bash
# ─────────────────────────────────────────────────────────────────────────────
# drift-check.sh — detect configuration drift from dotfiles
#
# Runs bootstrap --check and sends a macOS notification if drift is found.
# Designed to run weekly via launchd.
# ─────────────────────────────────────────────────────────────────────────────
set -euo pipefail

DOTFILES="$(cd "$(/usr/bin/dirname "${BASH_SOURCE[0]}")/.." && pwd)"
LOG_DIR="$HOME/.local/share/dotfiles"
LOG_FILE="$LOG_DIR/drift-check.log"
mkdir -p "$LOG_DIR"

cd "$DOTFILES"
status=0
report=$(/bin/zsh -lc 'exec "$1" --check --json' drift "$DOTFILES/bootstrap.sh") || status=$?
counts=$(/usr/bin/python3 - "$LOG_FILE" "$status" 3<<< "$report" <<'PYTHON'
import datetime, json, os, sys

try:
    result = json.load(os.fdopen(3))
    warnings, errors = result["warnings"], result["errors"]
    if not all(isinstance(group, list) and all(isinstance(v, str) for v in group)
               for group in (warnings, errors)):
        raise ValueError()
except (ValueError, KeyError, TypeError):
    warnings, errors = [], ["Invalid diagnostic report"]
if int(sys.argv[2]) and not errors:
    errors.append("Diagnostic exited without reporting its failure")
with open(sys.argv[1], "a") as log:
    print(datetime.datetime.now().strftime("── %Y-%m-%d %H:%M:%S ──"), file=log)
    print(f"Warnings: {len(warnings)} | Errors: {len(errors)}", file=log)
    for message in warnings + errors:
        print("  " + message, file=log)
    print(file=log)
print(len(warnings), len(errors))
PYTHON
)
read -r warnings errors <<< "$counts"
total=$((warnings + errors))

# Trim log to last 500 lines.
if [[ $(wc -l < "$LOG_FILE") -gt 500 ]]; then
  tail -500 "$LOG_FILE" > "$LOG_FILE.tmp" && mv "$LOG_FILE.tmp" "$LOG_FILE"
fi

# Notify if drift detected.
if [[ $total -gt 0 ]]; then
  osascript -e "display notification \"$total issue(s) found. Review mac check.\" with title \"dotfiles drift\" subtitle \"$warnings warning(s), $errors error(s)\""
fi

if (( errors )); then exit 1; fi
exit 0
