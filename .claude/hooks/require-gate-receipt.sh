#!/usr/bin/env bash
# Stop hook: fail-closed gate receipt requirement.
#
# A session may not stop (report "done") unless a real gate receipt exists:
# `.claude/receipts/latest.json`, written by the `gate` skill / gate loop.
#
# Fail-closed contract — the session is BLOCKED unless ALL of:
#   1. .claude/receipts/latest.json exists
#   2. it parses as JSON shaped {"status":"green","commands":[...]}
#      (status must be exactly "green"; commands must be a non-empty array)
#   3. its mtime is NEWER than the newest tracked source file's mtime
#      (a receipt older than the code it would certify certifies nothing)
#
# Exit 2 blocks the stop and shows stderr to the agent. Exit 0 allows it.

set -uo pipefail

cd "${CLAUDE_PROJECT_DIR:-.}" 2>/dev/null || { echo "BLOCKED: cannot cd to project dir" >&2; exit 2; }
[ -f mix.exs ] || exit 0   # not the Elixir project root -> not our gate

receipt=".claude/receipts/latest.json"

fail() {
  echo "BLOCKED: $*" >&2
  echo "ACTION: run the 'gate' skill now (mix compile --warnings-as-errors + mix test), then write the receipts block to .claude/receipts/latest.json as {\"status\":\"green\",\"commands\":[{\"command\":...,\"exit\":...}]}. A receipt older than your newest tracked source change is not a receipt — re-run the gate after your last edit." >&2
  exit 2
}

# 1. existence
[ -f "$receipt" ] || fail "no gate receipt at $receipt — 'done' was claimed without running the gate."

# 2. shape + exit codes + portable mtime freshness check (macOS + Linux)
python3 - "$receipt" <<'PY' || fail "gate receipt at $receipt failed validation or is stale — re-run the gate."
import json, os, subprocess, sys

receipt = sys.argv[1]
try:
    with open(receipt, "r", encoding="utf-8") as fh:
        doc = json.load(fh)
except Exception:
    sys.exit(1)

if not isinstance(doc, dict) or doc.get("status") != "green":
    sys.exit(1)
cmds = doc.get("commands")
if not isinstance(cmds, list) or len(cmds) == 0:
    sys.exit(1)
for c in cmds:
    if not isinstance(c, dict) or c.get("exit") != 0:
        sys.exit(1)

receipt_mtime = os.path.getmtime(receipt)
tracked = subprocess.check_output(
    ["git", "ls-files", "--", "lib/*.ex", "lib/*.exs", "test/*.exs", "native/*", "priv/*", "mix.exs", "config/*", ".claude/**"],
    stderr=subprocess.DEVNULL,
    text=True,
).splitlines()

newest_mtime = 0.0
for f in tracked:
    if f.startswith(".claude/receipts/") or not os.path.isfile(f):
        continue
    m = os.path.getmtime(f)
    if m > newest_mtime:
        newest_mtime = m

if receipt_mtime <= newest_mtime:
    sys.exit(1)
sys.exit(0)
PY

exit 0
