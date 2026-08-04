#!/usr/bin/env bash
#
# Snyk Secure at Inception — beforeShellExecution GATE hook (deterministic, blocking).
#
# Denies "git commit" / "git push" when Snyk Code (SAST) or Snyk Open Source (SCA)
# reports findings, so the agent cannot ship insecure code. Emits a Cursor
# permission decision JSON on stdout: {"permission":"allow|deny|ask", ...}.
#
# Scans are anchored to the git repo root, not the command's cwd, so they cover the
# whole project no matter which directory the agent runs the command from.
#
# Fail-open policy: if the Snyk CLI is missing or a scan errors (e.g. bad token),
# the command is ALLOWED with a warning rather than bricking the agent. Flip the
# marked lines to "deny" for fail-closed enforcement.
#
# Requires: snyk CLI on PATH, SNYK_TOKEN in env. No Evo / push key.
set -uo pipefail
ts() { date -u +"%Y-%m-%dT%H:%M:%SZ"; }

payload="$(cat)"
get() { # $1 = json key
  if command -v python3 >/dev/null 2>&1; then
    printf '%s' "$payload" | python3 -c "import sys,json;print(json.load(sys.stdin).get('$1',''))" 2>/dev/null && return
  fi
  printf ''
}

# decide <permission> [user_message] [agent_message] -> print JSON + exit 0
decide() {
  if command -v python3 >/dev/null 2>&1; then
    P="$1" U="${2:-}" A="${3:-}" python3 -c 'import os,json
o={"permission":os.environ["P"]}
if os.environ.get("U"): o["user_message"]=os.environ["U"]
if os.environ.get("A"): o["agent_message"]=os.environ["A"]
print(json.dumps(o))'
  else
    printf '{"permission":"%s"}' "$1"
  fi
  exit 0
}

cmd="$(get command)"
cwd="$(get cwd)"
BASEDIR="${cwd:-$(pwd)}"
ROOT="$(git -C "$BASEDIR" rev-parse --show-toplevel 2>/dev/null || echo "$BASEDIR")"
LOG="$ROOT/.cursor/hooks.log"
mkdir -p "$(dirname "$LOG")" 2>/dev/null || true

case "$cmd" in
  *"git commit"*|*"git push"*)
    if ! command -v snyk >/dev/null 2>&1; then
      echo "[$(ts)] gate: snyk not on PATH — fail-open ($cmd)" >> "$LOG"
      decide allow "" "Snyk CLI not found; commit allowed but NOT scanned."   # -> deny for fail-closed
    fi
    ( cd "$ROOT" && snyk code test . ) >/dev/null 2>&1; sast=$?
    ( cd "$ROOT" && snyk test )        >/dev/null 2>&1; sca=$?
    echo "[$(ts)] gate: '$cmd' -> SAST exit=$sast SCA exit=$sca" >> "$LOG"
    if [ "$sast" -eq 1 ] || [ "$sca" -eq 1 ]; then
      echo "[$(ts)] gate: DENY '$cmd'" >> "$LOG"
      decide deny "Blocked by Snyk: unresolved security findings." \
        "Snyk found issues (SAST exit=$sast, SCA exit=$sca). Run 'snyk code test' and 'snyk test', fix the findings, then retry the commit."
    fi
    if [ "$sast" -eq 2 ] || [ "$sca" -eq 2 ]; then
      echo "[$(ts)] gate: scan error — fail-open ($cmd)" >> "$LOG"
      decide allow "" "Snyk scan errored (check SNYK_TOKEN); commit allowed but unverified."   # -> deny for fail-closed
    fi
    echo "[$(ts)] gate: ALLOW (clean) '$cmd'" >> "$LOG"
    decide allow "" "Snyk scan clean — no new findings."
    ;;
  *"npm install"*|*"npm i "*|*"yarn add"*|*"pnpm add"*|*"pip install"*)
    echo "[$(ts)] gate: install observed '$cmd'" >> "$LOG"
    decide allow "" "New dependency: run a Snyk package health check (Snyk MCP snyk_package_health_check). The lockfile is scanned on edit and the commit gate blocks vulnerable deps."
    ;;
  *)
    decide allow
    ;;
esac
