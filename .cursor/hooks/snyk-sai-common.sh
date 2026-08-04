#!/usr/bin/env bash
#
# Snyk Secure at Inception — shared helpers (source this; do not execute).
#
# Provides deterministic Snyk scanning + baseline building used by both the
# sessionStart baseline hook and the beforeShellExecution commit gate, so the
# two stay in lockstep. All filesystem access lives here in bash; the python
# helper is a pure stdin->stdout filter.
#
# Requires: snyk CLI on PATH, SNYK_TOKEN in env, python3, awk.

SAI_COMMON_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SAI_FP_PY="$SAI_COMMON_DIR/snyk_fingerprints.py"

# sai_run_scans <scan_dir> <sast_json_out> <sca_json_out>
# Runs SAST (snyk code test) + SCA (snyk test) anchored at <scan_dir>.
# Sets globals SAI_SAST_RC / SAI_SCA_RC (snyk exit codes:
# 0=clean, 1=findings, 2=error/auth, 3=no supported projects).
sai_run_scans() {
  local dir="$1" sast_out="$2" sca_out="$3"
  ( cd "$dir" && snyk code test . --json ) >"$sast_out" 2>/dev/null
  SAI_SAST_RC=$?
  ( cd "$dir" && snyk test --json ) >"$sca_out" 2>/dev/null
  SAI_SCA_RC=$?
}

# sai_findings_tsv <sast_json> <sca_json>
# Prints "<fingerprint>\t<detail>" lines for all findings in the scan outputs.
sai_findings_tsv() {
  python3 "$SAI_FP_PY" --kind sast < "$1"
  python3 "$SAI_FP_PY" --kind sca  < "$2"
}

# sai_build_baseline <scan_dir> <baseline_out>
# Scans <scan_dir> and writes a {"fingerprints":[...]} JSON baseline to <baseline_out>.
# Returns non-zero (without writing) if the SAST scan errored (e.g. bad SNYK_TOKEN),
# so callers can fall back rather than record a misleading/empty baseline.
sai_build_baseline() {
  local dir="$1" out="$2" tmp
  tmp="$(mktemp -d)"
  sai_run_scans "$dir" "$tmp/sast.json" "$tmp/sca.json"
  if [ "${SAI_SAST_RC:-2}" -eq 2 ]; then
    rm -rf "$tmp"
    return 1
  fi
  sai_findings_tsv "$tmp/sast.json" "$tmp/sca.json" \
    | awk -F'\t' 'NF{print $1}' | sort -u \
    | python3 "$SAI_FP_PY" --kind baseline > "$out"
  rm -rf "$tmp"
  return 0
}
