#!/usr/bin/env bash
#
# Snyk Secure at Inception — afterFileEdit SCAN hook (observe + surface).
#
# SAST (snyk code test) on source edits; SCA (snyk test) when a dependency
# manifest/lockfile changes. afterFileEdit is observational in Cursor (it cannot
# block), so this always exits 0 — it runs the scan deterministically and surfaces
# findings for the agent to fix. The beforeShellExecution gate is what blocks.
#
# Requires: snyk CLI on PATH, SNYK_TOKEN in env. Entitlements: Snyk Code (SAST),
# Snyk Open Source (SCA). No Evo / push key.
set -uo pipefail

ROOT="$(git rev-parse --show-toplevel 2>/dev/null || pwd)"
LOG="$ROOT/.cursor/hooks.log"
mkdir -p "$(dirname "$LOG")" 2>/dev/null || true
ts() { date -u +"%Y-%m-%dT%H:%M:%SZ"; }

payload="$(cat)"
get() { # $1 = json key
  if command -v python3 >/dev/null 2>&1; then
    printf '%s' "$payload" | python3 -c "import sys,json;print(json.load(sys.stdin).get('$1',''))" 2>/dev/null && return
  fi
  if command -v jq >/dev/null 2>&1; then
    printf '%s' "$payload" | jq -r ".$1 // empty" 2>/dev/null && return
  fi
  printf ''
}

file_path="$(get file_path)"
[ -z "$file_path" ] && exit 0

if ! command -v snyk >/dev/null 2>&1; then
  echo "[$(ts)] scan: snyk CLI not on PATH, skipping ($file_path)" >> "$LOG"
  exit 0
fi

case "$(basename "$file_path")" in
  package.json|package-lock.json|yarn.lock|pnpm-lock.yaml|requirements.txt|Pipfile|Pipfile.lock|pom.xml|build.gradle|go.mod|go.sum|Gemfile|Gemfile.lock|composer.json|composer.lock)
    ( cd "$ROOT" && snyk test ) >/dev/null 2>&1; rc=$?
    echo "[$(ts)] scan(SCA): manifest '$(basename "$file_path")' changed -> snyk test exit=$rc" >> "$LOG"
    ;;
  *)
    snyk code test "$file_path" >/dev/null 2>&1; rc=$?
    echo "[$(ts)] scan(SAST): '$file_path' -> snyk code test exit=$rc" >> "$LOG"
    ;;
esac
# exit codes: 0=clean, 1=findings, 2=error/auth, 3=no supported projects.
[ "${rc:-0}" -eq 1 ] && echo "[$(ts)] scan: FINDINGS surfaced for '$file_path'" >> "$LOG"
[ "${rc:-0}" -eq 2 ] && echo "[$(ts)] scan: ERROR (check SNYK_TOKEN) for '$file_path'" >> "$LOG"
exit 0
