#!/usr/bin/env python3
"""Expand SP02.1b and SP02.2 controlled fixtures as inert data."""
import argparse
import json
from pathlib import Path

parser = argparse.ArgumentParser()
parser.add_argument("profile", choices=("grammar", "numeric"))
args = parser.parse_args()
case_file = "RangeFilterCases.json" if args.profile == "grammar" else "NumericKeyCases.json"
modes = ("lax", "strict", "strict2")
rows = []
for case in json.loads(Path(__file__).with_name(case_file).read_text()):
    for mode in modes:
        expected = "syntax" if mode in case.get("syntaxModes", []) else case.get("outcome", "output")
        row = {"id": f"sp022/{args.profile}/{case['name']}/{mode}", "sourceBytes": list(case["source"].encode()),
               "mode": mode, "expected": expected,
               "expectedCalls": case.get("calls", {}) if expected == "output" else {}}
        if expected == "output":
            row["expectedBytes"] = list(case["output"].encode())
        for flag in ("observationOnly", "swiftOnly", "trace"):
            if flag in case:
                row[flag] = case[flag]
        rows.append(row)
assert len({row["id"] for row in rows}) == len(rows)
print(json.dumps(rows, sort_keys=True))
