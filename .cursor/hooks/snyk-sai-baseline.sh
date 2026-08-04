#!/usr/bin/env bash
#
# Snyk Secure at Inception — sessionStart BASELINE hook.
#
# Runs once at the start of a session and records the fingerprints of findings
# that ALREADY exist in the (freshly cloned) repo into .cursor/.snyk-baseline.json.
# The beforeShellExecution gate then blocks a commit/push only on findings whose
# fingerprints are NOT in this baseline — i.e. new issues introduced this session,
# not pre-existing ones.
#
# Always exits 0 (never blocks session start). If the scan can't run (missing
# snyk CLI / bad SNYK_TOKEN) no baseline is written, and the gate rebuilds one
# from pristine HEAD on demand.
#
# Requires: snyk CLI on PATH, SNYK_TOKEN in env, python3.
set -uo pipefail

SAI_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=/dev/null
. "$SAI_DIR/snyk-sai-common.sh"

ROOT="$(git -C "$SAI_DIR" rev-parse --show-toplevel 2>/dev/null || pwd)"
LOG="$ROOT/.cursor/hooks.log"
BASELINE="$ROOT/.cursor/.snyk-baseline.json"
mkdir -p "$(dirname "$LOG")" 2>/dev/null || true
ts() { date -u +"%Y-%m-%dT%H:%M:%SZ"; }

# Drain any stdin payload Cursor sends (unused here).
cat >/dev/null 2>&1 || true

if ! command -v snyk >/dev/null 2>&1; then
  echo "[$(ts)] baseline: snyk CLI not on PATH; no baseline written" >> "$LOG"
  exit 0
fi

if sai_build_baseline "$ROOT" "$BASELINE"; then
  n="$(python3 "$SAI_DIR/snyk_fingerprints.py" --kind readbaseline < "$BASELINE" 2>/dev/null | grep -c . || echo '?')"
  echo "[$(ts)] baseline: recorded $n pre-existing fingerprint(s) (SAST exit=${SAI_SAST_RC:-?} SCA exit=${SAI_SCA_RC:-?}) -> $BASELINE" >> "$LOG"
else
  echo "[$(ts)] baseline: scan failed (check SNYK_TOKEN); no baseline written — gate will rebuild from HEAD" >> "$LOG"
fi

exit 0
