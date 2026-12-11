#!/usr/bin/env python3
"""Expand authored SP02.1 data, without evaluating Liquid or reference code."""
import json
from pathlib import Path

modes = ("lax", "strict", "strict2")
cases = json.loads(Path(__file__).with_name("PrimaryCases.json").read_text())
rows = []
for case in cases:
    for mode in case.get("modes", modes):
        row = {"id": f"sp021/{case['name']}/{mode}", "sourceBytes": list(case["source"].encode()),
               "mode": mode, "expected": case.get("outcome", "output"),
               "expectedCalls": case.get("calls", {})}
        if "output" in case:
            row["expectedBytes"] = list(case["output"].encode())
        rows.append(row)
assert len({row["id"] for row in rows}) == len(rows)
print(json.dumps(rows, ensure_ascii=False, sort_keys=True))
