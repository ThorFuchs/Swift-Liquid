#!/usr/bin/env python3
"""Expand exact authored cases and the approved SP02.1a admission overlay."""
import argparse
import json
from pathlib import Path

parser = argparse.ArgumentParser()
parser.add_argument("profile", choices=("lookup", "primary-transition"))
parser.add_argument("previous", nargs="?", type=Path)
args = parser.parse_args()
modes = ("lax", "strict", "strict2")
if args.profile == "lookup":
    cases = json.loads(Path(__file__).with_name("EmptyKeyCases.json").read_text())
    rows = []
    for case in cases:
        for mode in case.get("modes", modes):
            row = {"id": f"sp021a/{case['name']}/{mode}", "sourceBytes": list(case["source"].encode()),
                   "mode": mode, "expected": case.get("outcome", "output"),
                   "expectedCalls": case.get("calls", {})}
            for flag in ("observationOnly", "legacyOnly", "swiftOnly"):
                if case.get(flag):
                    row[flag] = True
            if "output" in case:
                row["expectedBytes"] = list(case["output"].encode())
            rows.append(row)
else:
    rows = json.loads(args.previous.read_text())
    changed = []
    for row in rows:
        if row["id"] == f"sp021/empty-key/{row['mode']}":
            assert bytes(row["sourceBytes"]) == b"{{ obj[''] }}" and row["expected"] == "unsupported"
            assert row["mode"] in modes and row["expectedCalls"] == {} and "expectedBytes" not in row
            row["expected"] = "output"
            row["expectedBytes"] = list(b"empty key")
            changed.append(row["mode"])
    assert set(changed) == set(modes) and len(changed) == 3 and len(rows) == 189
assert len({row["id"] for row in rows}) == len(rows)
print(json.dumps(rows, sort_keys=True))
