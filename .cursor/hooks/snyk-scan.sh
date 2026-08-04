#!/usr/bin/env bash
#
# Cursor afterFileEdit hook: run Snyk Code against each file the agent edits.
#
# Non-blocking (logging-only) first pass — it always exits 0 so it never gates
# the agent. Once you've confirmed it fires and authenticates, you can flip it to
# fail-closed via "failClosed": true in .cursor/hooks.json and a non-zero exit here.
#
# Verified against Cursor's hooks contract: afterFileEdit receives a JSON payload
# on stdin with a "file_path" (absolute path) field.
#
# Requirements in the run environment: snyk CLI on PATH, SNYK_TOKEN set at runtime.

set -uo pipefail

LOG=".cursor/hooks.log"
ts() { date -u +"%Y-%m-%dT%H:%M:%SZ"; }

# Read the JSON payload Cursor sends on stdin.
payload="$(cat)"

# Extract file_path without hard-depending on jq (jq is a common missing-binary
# failure point in fresh cloud VMs). Try jq, then python3, then node.
extract_file_path() {
  if command -v jq >/dev/null 2>&1; then
    printf '%s' "$payload" | jq -r '.file_path // empty' 2>/dev/null && return
  fi
  if command -v python3 >/dev/null 2>&1; then
    printf '%s' "$payload" | python3 -c 'import sys,json;print(json.load(sys.stdin).get("file_path",""))' 2>/dev/null && return
  fi
  if command -v node >/dev/null 2>&1; then
    printf '%s' "$payload" | node -e 'let s="";process.stdin.on("data",d=>s+=d).on("end",()=>{try{process.stdout.write(JSON.parse(s).file_path||"")}catch(e){}})' 2>/dev/null && return
  fi
  printf ''
}

file_path="$(extract_file_path)"

if [ -z "$file_path" ]; then
  echo "[$(ts)] snyk-hook: no file_path in payload, skipping" >> "$LOG"
  exit 0
fi

if ! command -v snyk >/dev/null 2>&1; then
  echo "[$(ts)] snyk-hook: snyk CLI not on PATH, skipping ($file_path)" >> "$LOG"
  exit 0
fi

# Run Snyk Code on the edited file. Capture output + exit code for the log.
scan_out="$(snyk code test "$file_path" 2>&1)"
scan_rc=$?

echo "[$(ts)] snyk-hook: scanned $file_path (snyk code test exit=$scan_rc)" >> "$LOG"
# Snyk exit codes: 0 = no issues, 1 = issues found, 2 = error/failure.
if [ "$scan_rc" -eq 2 ]; then
  echo "[$(ts)] snyk-hook: scan errored (auth? path?) — output below:" >> "$LOG"
  printf '%s\n' "$scan_out" | sed 's/^/    /' >> "$LOG"
elif [ "$scan_rc" -eq 1 ]; then
  echo "[$(ts)] snyk-hook: FINDINGS reported for $file_path" >> "$LOG"
fi

# Always non-blocking on this first pass.
exit 0
