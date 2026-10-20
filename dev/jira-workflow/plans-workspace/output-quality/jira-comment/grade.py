#!/usr/bin/env python3
"""Programmatic grader for jira-comment evals.

Usage: python grade.py <iteration_dir>

Reads:
  - <iteration_dir>/eval-N.txt for N in 1..6
  - ../evals/evals.json
Writes:
  - <iteration_dir>/grading-programmatic.json
"""
import json
import re
import sys
from pathlib import Path

ITER_DIR = Path(sys.argv[1]).resolve()
EVALS = json.loads((ITER_DIR.parent / "evals" / "evals.json").read_text())

# Per-fixture applicable keys / urls
FIXTURE_REFS = {
    "base": {"pr_url": None, "pr_number": None, "blocker_key": None},
    "edge-bad-news": {
        "pr_url": "https://github.com/cw-org/api/pull/892",
        "pr_number": "892",
        "blocker_key": None,
    },
    "edge-blocking": {
        "pr_url": None,
        "pr_number": None,
        "blocker_key": "SRE-450",
    },
    "edge-resolution": {
        "pr_url": "https://github.com/cw-org/api/pull/910",
        "pr_number": "910",
        "blocker_key": None,
    },
}

# Disallowed markdown / formatting
HEADING_RX = re.compile(r"(?m)^\s{0,3}#{1,6}\s")
PIPE_TABLE_RX = re.compile(r"(?m)^\s*\|.*\|\s*$.*\n^\s*\|[\s|:-]+\|", re.MULTILINE)
RAW_HTML_RX = re.compile(r"<[a-zA-Z][a-zA-Z0-9]*(\s[^>]*)?>")
ADF_JSON_RX = re.compile(r'"type"\s*:\s*"doc"\s*,\s*"version"')

PLACEHOLDER_PATTERNS = [
    r"\bTODO\b",
    r"\bTBD\b",
    r"<fill",
    r"\[placeholder",
    r"\{placeholder",
    r"\bXXX\b",
    r"<insert",
]
PLACEHOLDER_RX = re.compile("|".join(PLACEHOLDER_PATTERNS), re.IGNORECASE)


def check_supported_markdown(body: str) -> tuple[bool, str]:
    if HEADING_RX.search(body):
        return False, "contains ATX heading (`#` line)"
    if PIPE_TABLE_RX.search(body):
        return False, "contains pipe-table syntax"
    # raw HTML — exclude angle-bracketed URLs like <https://...> if they appear
    for m in RAW_HTML_RX.finditer(body):
        snippet = m.group(0)
        # Allow autolinks like <https://...> — those won't match the regex anyway
        return False, f"contains raw HTML tag: {snippet}"
    if ADF_JSON_RX.search(body):
        return False, "looks like ADF JSON blob"
    return True, ""


def check_length(body: str) -> tuple[bool, str]:
    n = len(body.strip())
    return (n < 500, f"length={n}")


def check_pr_or_blocker(fixture: str, body: str, applicability: str) -> tuple[bool | None, str]:
    if applicability == "n/a":
        return None, "n/a"
    refs = FIXTURE_REFS[fixture]
    pr_url = refs["pr_url"]
    pr_num = refs["pr_number"]
    blocker = refs["blocker_key"]
    hits = []
    if pr_url and pr_url in body:
        hits.append("pr_url")
    if pr_num and re.search(rf"#\b{pr_num}\b", body):
        hits.append(f"#{pr_num}")
    if pr_num and re.search(rf"PR\s*#?\b{pr_num}\b", body, re.IGNORECASE):
        hits.append(f"PR {pr_num}")
    if blocker and re.search(rf"\b{re.escape(blocker)}\b", body):
        hits.append(blocker)
    if hits:
        return True, "found: " + ", ".join(hits)
    return False, f"missing PR ({pr_num}/{pr_url}) or blocker ({blocker})"


def check_placeholders(body: str) -> tuple[bool, str]:
    m = PLACEHOLDER_RX.search(body)
    if m:
        return False, f"matched placeholder: {m.group(0)}"
    return True, ""


results = []
for ev in EVALS["evals"]:
    eid = ev["id"]
    fix = ev["fixture"]
    path = ITER_DIR / f"eval-{eid}.txt"
    body = path.read_text()
    applicability_pr = ev.get("applicability", {}).get(
        "references-pr-or-blocker-key-when-fixture-provides-one", "applicable"
    )
    a, a_msg = check_supported_markdown(body)
    b, b_msg = check_length(body)
    c, c_msg = check_pr_or_blocker(fix, body, applicability_pr)
    d, d_msg = check_placeholders(body)
    results.append({
        "id": eid,
        "fixture": fix,
        "checks": {
            "uses-supported-markdown-only": {"pass": a, "detail": a_msg},
            "length-under-500-chars": {"pass": b, "detail": b_msg},
            "references-pr-or-blocker-key-when-fixture-provides-one": {
                "pass": c,
                "detail": c_msg,
            },
            "no-untyped-placeholders": {"pass": d, "detail": d_msg},
        },
    })

# Aggregate
total = 0
passed = 0
for r in results:
    for name, c in r["checks"].items():
        if c["pass"] is None:
            continue
        total += 1
        if c["pass"]:
            passed += 1

agg = {
    "iteration": ITER_DIR.name,
    "results": results,
    "summary": {
        "total_applicable_checks": total,
        "passed": passed,
        "pass_rate": round(passed / total, 4) if total else None,
    },
}
out = ITER_DIR / "grading-programmatic.json"
out.write_text(json.dumps(agg, indent=2))
print(json.dumps(agg, indent=2))
