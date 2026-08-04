#!/usr/bin/env bash
#
# Snyk Secure at Inception — beforeShellExecution GATE hook (deterministic, blocking).
#
# Denies "git commit" / "git push" when Snyk Code (SAST) or Snyk Open Source (SCA)
# reports findings that are NOT in the session baseline (.cursor/.snyk-baseline.json)
# — i.e. issues introduced during this session. Pre-existing findings recorded in
# the baseline do NOT block, so the gate is scoped to newly added problems.
#
# The baseline is normally written by the sessionStart hook (snyk-sai-baseline.sh).
# If it is missing (e.g. sessionStart did not run), this gate rebuilds it from a
# pristine HEAD worktree, so "new" always means "not already committed in HEAD".
#
# Emits a Cursor permission decision JSON on stdout: {"permission":"allow|deny", ...}.
# Fail-open policy: if the Snyk CLI is missing or a scan errors (e.g. bad token),
# the command is ALLOWED with a warning rather than bricking the agent. Flip the
# marked lines to "deny" for fail-closed enforcement.
#
# Requires: snyk CLI on PATH, SNYK_TOKEN in env, python3. No Evo / push key.
set -uo pipefail

SAI_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=/dev/null
. "$SAI_DIR/snyk-sai-common.sh"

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
BASELINE="$ROOT/.cursor/.snyk-baseline.json"
mkdir -p "$(dirname "$LOG")" 2>/dev/null || true

# ensure_baseline: rebuild from pristine HEAD if the session baseline is absent.
ensure_baseline() {
  [ -f "$BASELINE" ] && return 0
  echo "[$(ts)] gate: no session baseline; rebuilding from HEAD" >> "$LOG"
  local wt
  wt="$(mktemp -d)"
  if git -C "$ROOT" worktree add -q --detach "$wt" HEAD 2>/dev/null; then
    if sai_build_baseline "$wt" "$BASELINE"; then
      echo "[$(ts)] gate: baseline rebuilt from HEAD" >> "$LOG"
    else
      echo "[$(ts)] gate: HEAD baseline scan failed" >> "$LOG"
    fi
    git -C "$ROOT" worktree remove --force "$wt" 2>/dev/null
  else
    echo "[$(ts)] gate: 'git worktree add' failed; cannot build baseline" >> "$LOG"
  fi
  rm -rf "$wt" 2>/dev/null
  [ -f "$BASELINE" ]
}

case "$cmd" in
  *"git commit"*|*"git push"*)
    if ! command -v snyk >/dev/null 2>&1; then
      echo "[$(ts)] gate: snyk not on PATH — fail-open ($cmd)" >> "$LOG"
      decide allow "" "Snyk CLI not found; commit allowed but NOT scanned."   # -> deny for fail-closed
    fi

    ensure_baseline || echo "[$(ts)] gate: proceeding without baseline (treating all findings as new)" >> "$LOG"

    tmp="$(mktemp -d)"
    sai_run_scans "$ROOT" "$tmp/sast.json" "$tmp/sca.json"
    echo "[$(ts)] gate: '$cmd' -> SAST exit=${SAI_SAST_RC} SCA exit=${SAI_SCA_RC}" >> "$LOG"

    if [ "${SAI_SAST_RC}" -eq 2 ] || [ "${SAI_SCA_RC}" -eq 2 ]; then
      echo "[$(ts)] gate: scan error — fail-open ($cmd)" >> "$LOG"
      rm -rf "$tmp"
      decide allow "" "Snyk scan errored (check SNYK_TOKEN); commit allowed but unverified."   # -> deny for fail-closed
    fi

    # New findings = current findings whose fingerprint is not in the baseline.
    base_fps="$(python3 "$SAI_DIR/snyk_fingerprints.py" --kind readbaseline < "$BASELINE" 2>/dev/null)"
    cur_tsv="$(sai_findings_tsv "$tmp/sast.json" "$tmp/sca.json")"
    rm -rf "$tmp"
    new="$(awk -F'\t' 'NR==FNR{b[$0]=1;next} ($1 in b){next} NF{print $2}' \
            <(printf '%s\n' "$base_fps") <(printf '%s\n' "$cur_tsv"))"

    if [ -n "$new" ]; then
      count="$(printf '%s\n' "$new" | grep -c .)"
      echo "[$(ts)] gate: DENY '$cmd' — $count new finding(s):" >> "$LOG"
      printf '%s\n' "$new" | sed 's/^/    /' >> "$LOG"
      decide deny "Blocked by Snyk: $count new security finding(s) introduced this session." \
        "New Snyk findings not in the session baseline:
$(printf '%s' "$new" | head -10)

Fix these at the source, then retry the commit. Pre-existing findings are baselined and do not block."
    fi

    echo "[$(ts)] gate: ALLOW (no new findings vs baseline) '$cmd'" >> "$LOG"
    decide allow "" "Snyk: no new findings vs session baseline."
    ;;
  *"npm install"*|*"npm i "*|*"yarn add"*|*"pnpm add"*|*"pip install"*)
    echo "[$(ts)] gate: install observed '$cmd'" >> "$LOG"
    decide allow "" "New dependency: run a Snyk package health check (Snyk MCP snyk_package_health_check). The lockfile is scanned on edit and the commit gate blocks newly introduced vulnerable deps."
    ;;
  *)
    decide allow
    ;;
esac
