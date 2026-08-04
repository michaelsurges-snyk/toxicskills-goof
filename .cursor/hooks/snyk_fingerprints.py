#!/usr/bin/env python3
"""Snyk Secure at Inception — fingerprint helper (pure stdin -> stdout filter).

Intentionally does no filesystem access (no open()/path handling): all file I/O is
done by the calling bash hooks. This keeps the helper itself clean under Snyk Code
(e.g. no Path Traversal findings) so it never contributes to the very baseline it
helps compute.

Modes (via --kind), all reading stdin and writing stdout:
  sast         : Snyk Code SARIF JSON        -> "<fingerprint>\\t<detail>" lines
  sca          : Snyk Open Source test JSON  -> "<fingerprint>\\t<detail>" lines
  baseline     : fingerprint lines           -> {"fingerprints":[...]} JSON
  readbaseline : {"fingerprints":[...]} JSON -> fingerprint lines

Fingerprint scheme:
  SAST: "sast|<ruleId>|<uri>|<fp>"  (<fp> = SARIF fingerprints["1"] rolling hash,
        with fallbacks) — stable across line shifts.
  SCA : "sca|<vulnId>|<package>"
"""
import argparse
import json
import sys


def _emit_sast(data):
    if not isinstance(data, dict):
        return
    for run in data.get("runs", []) or []:
        for r in run.get("results", []) or []:
            rule = r.get("ruleId", "?")
            uri, line = "?", 0
            locs = r.get("locations") or []
            if locs:
                pl = locs[0].get("physicalLocation", {}) or {}
                uri = (pl.get("artifactLocation", {}) or {}).get("uri", "?")
                line = (pl.get("region", {}) or {}).get("startLine", 0)
            fpd = r.get("fingerprints", {}) or {}
            fp = fpd.get("1") or fpd.get("0") or ("L%s" % line)
            print("sast|%s|%s|%s\t[SAST %s] %s - %s:%s" % (
                rule, uri, fp, r.get("level", "issue"), rule, uri, line))


def _emit_sca(data):
    items = data if isinstance(data, list) else ([data] if isinstance(data, dict) else [])
    for it in items:
        if not isinstance(it, dict):
            continue
        for v in it.get("vulnerabilities", []) or []:
            vid = v.get("id", "?")
            pkg = v.get("packageName") or v.get("name", "?")
            ver = v.get("version", "")
            print("sca|%s|%s\t[SCA %s] %s in %s@%s" % (
                vid, pkg, v.get("severity", "issue"), vid, pkg, ver))


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--kind", required=True,
                    choices=["sast", "sca", "baseline", "readbaseline"])
    kind = ap.parse_args().kind

    if kind == "baseline":
        fps = sorted({ln.strip() for ln in sys.stdin if ln.strip()})
        json.dump({"fingerprints": fps}, sys.stdout, indent=2)
        sys.stdout.write("\n")
        return 0

    if kind == "readbaseline":
        try:
            data = json.load(sys.stdin)
        except Exception:
            return 0
        for fp in data.get("fingerprints", []) if isinstance(data, dict) else []:
            print(fp)
        return 0

    try:
        data = json.load(sys.stdin)
    except Exception:
        return 0
    if kind == "sast":
        _emit_sast(data)
    else:
        _emit_sca(data)
    return 0


if __name__ == "__main__":
    sys.exit(main())
