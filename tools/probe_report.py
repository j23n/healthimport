#!/usr/bin/env python3
"""Compares what HealthKit did in the probe with coverage.json. Fails when the made-up export wasn't imported right.

    python3 tools/probe_report.py .build/probe/report.json
"""
import json
import os
import sys

COVERAGE = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "Sources", "Coverage", "coverage.json")


def compare(report, types):
    """Lines of Markdown: where coverage.json is wrong or open, then the checks."""
    outcomes = {t["name"]: t for t in report["types"]}
    answers = {"saved": "yes", "disallowed": "no"}
    wrong, settled, open_ones = [], [], []
    for name, known in sorted(types.items()):
        result = outcomes.get(name)
        if known["kind"] == "correlation" or result is None:
            continue
        outcome = result["outcome"]
        detail = f" ({result['detail']})" if result.get("detail") else ""
        answer = answers.get(outcome)
        if answer is None and not (outcome == "missing" and known["write"] == "no"):
            open_ones.append(f"- `{name}`: {outcome}{detail}")
        elif answer and known["write"] == "test":
            settled.append(f"- `{name}`: {answer}")
        elif answer and answer != known["write"]:
            wrong.append(f"- `{name}`: coverage.json says {known['write']}, HealthKit says {answer}")
    # Every category type lists "not applicable", but only those without other values take it.
    refused = [f"- `{t['name']}`: {t['detail']}" for t in report["types"]
               if t["outcome"] == "saved" and any("NotApplicable" not in part for part in (t.get("detail") or "NotApplicable").split("; "))]
    counts = {}
    for result in report["types"]:
        counts[result["outcome"]] = counts.get(result["outcome"], 0) + 1
    lines = [f"# HealthKit probe, {report['system']}", "", ", ".join(f"{n} {o}" for o, n in sorted(counts.items())), ""]
    for title, rows in (("coverage.json is wrong", wrong), ("Now settled", settled), ("No answer", open_ones), ("Saved, but not with every value", refused)):
        lines += [f"## {title}", ""] + (rows or ["Nothing."]) + [""]
    lines += ["## Checks", ""] + [f"- {c['name']}: {c['result']}" for c in report["checks"]] + [""]
    limits = {}
    for result in report["types"]:
        if result.get("longestSeconds"):
            limits.setdefault(result["longestSeconds"] / 3600, []).append(result["name"])
    lines += ["## Longest record", ""]
    lines += [f"- {hours:g} hours: {', '.join(names) if len(names) < 40 else f'{len(names)} types'}" for hours, names in sorted(limits.items())]
    return lines


def import_failed(report):
    """Whether the check of the importer itself failed, or is missing. The other checks only find out what HealthKit does."""
    return not any(c["name"].startswith("Import") and not c["result"].startswith("FAILED") for c in report["checks"])


if __name__ == "__main__":
    with open(sys.argv[1], encoding="utf-8") as file:
        report = json.load(file)
    with open(COVERAGE, encoding="utf-8") as file:
        print("\n".join(compare(report, json.load(file)["types"])))
    sys.exit(import_failed(report))
