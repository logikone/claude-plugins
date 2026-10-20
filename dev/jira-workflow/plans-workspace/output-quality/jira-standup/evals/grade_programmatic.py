#!/usr/bin/env python3
"""Grade programmatic assertions for jira-standup eval outputs.

Usage:
    python grade_programmatic.py <iteration-dir>

Expects:
    <iteration-dir>/eval-<id>/output.txt
Writes:
    <iteration-dir>/eval-<id>/grading_programmatic.json
    <iteration-dir>/programmatic_summary.json
"""
import json
import re
import sys
from pathlib import Path

NONE_PHRASES = [
    "none",
    "no blockers",
    "no blocker",
    "nothing",
    "n/a",
    "—",
    "-",
    "no items",
]

HEADER_PATTERNS = {
    "yesterday": re.compile(r"(?im)^[\s>*#_\-]*\**\s*yesterday\b"),
    "today": re.compile(r"(?im)^[\s>*#_\-]*\**\s*today\b"),
    "blockers": re.compile(r"(?im)^[\s>*#_\-]*\**\s*blockers?\b"),
}


def all_three_headers_present(text: str) -> tuple[bool, str]:
    missing = [h for h, pat in HEADER_PATTERNS.items() if not pat.search(text)]
    if missing:
        return False, f"missing headers: {missing}"
    return True, "all three headers present"


def split_sections(text: str) -> dict[str, str]:
    """Split standup into yesterday/today/blockers section bodies."""
    # Find header positions in order of appearance.
    found = []
    for name, pat in HEADER_PATTERNS.items():
        m = pat.search(text)
        if m:
            found.append((m.start(), name))
    found.sort()
    sections: dict[str, str] = {}
    for i, (start, name) in enumerate(found):
        end = found[i + 1][0] if i + 1 < len(found) else len(text)
        # body is from end-of-header-line to end
        nl = text.find("\n", start)
        body_start = nl + 1 if nl != -1 else start
        sections[name] = text[body_start:end].strip()
    return sections


def section_has_content(body: str) -> bool:
    """Returns True if section has bullet content OR an explicit 'None' marker."""
    if not body:
        return False
    lines = [ln.strip() for ln in body.splitlines() if ln.strip()]
    if not lines:
        return False
    # Bulleted issue line, e.g. "- DEMO-1234 ..." or "* DEMO-1234 ..."
    for ln in lines:
        if re.match(r"^[\-\*•]", ln) and len(ln) > 2:
            return True
        # Plain non-bulleted content also acceptable if it has issue refs or text
        if re.search(r"[A-Z]{2,}-\d+", ln):
            return True
    # Explicit "none" marker as standalone text
    joined = " ".join(lines).lower()
    for phrase in NONE_PHRASES:
        if phrase in joined and len(joined) < 80:
            return True
    return False


def section_filled_or_none(text: str) -> tuple[bool, str]:
    sections = split_sections(text)
    failures = []
    for name in ("yesterday", "today", "blockers"):
        body = sections.get(name, "")
        if not section_has_content(body):
            failures.append(name)
    if failures:
        return False, f"empty/non-explicit sections: {failures}"
    return True, "all sections filled or explicit-none"


def word_count_lt_300(text: str) -> tuple[bool, str]:
    n = len(text.split())
    return (n < 300, f"word count = {n}")


CHECKS = {
    "has-yesterday-today-blockers-sections": all_three_headers_present,
    "each-section-non-empty-or-explicit-none": section_filled_or_none,
    "output-length-under-300-words": word_count_lt_300,
}


def main() -> int:
    if len(sys.argv) != 2:
        print(__doc__)
        return 2
    iter_dir = Path(sys.argv[1])
    if not iter_dir.is_dir():
        print(f"not a directory: {iter_dir}")
        return 2

    evals_path = iter_dir.parent / "evals" / "evals.json"
    evals = json.loads(evals_path.read_text())["evals"]

    summary = {"iteration_dir": str(iter_dir), "results": []}
    total_checks = 0
    total_passes = 0

    for ev in evals:
        eid = ev["id"]
        out_path = iter_dir / f"eval-{eid}" / "output.txt"
        if not out_path.exists():
            print(f"missing output: {out_path}")
            continue
        text = out_path.read_text()
        per_eval = {"id": eid, "fixture": ev["fixture"], "checks": []}
        for assertion in ev["assertions"]:
            if assertion["kind"] != "programmatic":
                continue
            name = assertion["name"]
            fn = CHECKS.get(name)
            if fn is None:
                per_eval["checks"].append(
                    {"name": name, "pass": False, "reason": "no checker"}
                )
                total_checks += 1
                continue
            ok, reason = fn(text)
            per_eval["checks"].append({"name": name, "pass": ok, "reason": reason})
            total_checks += 1
            if ok:
                total_passes += 1
        (iter_dir / f"eval-{eid}" / "grading_programmatic.json").write_text(
            json.dumps(per_eval, indent=2)
        )
        summary["results"].append(per_eval)

    summary["total_checks"] = total_checks
    summary["total_passes"] = total_passes
    summary["pass_rate"] = round(100.0 * total_passes / total_checks, 1) if total_checks else 0
    (iter_dir / "programmatic_summary.json").write_text(json.dumps(summary, indent=2))
    print(json.dumps(summary, indent=2))
    return 0


if __name__ == "__main__":
    sys.exit(main())
