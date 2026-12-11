#!/usr/bin/env python3
import json
from pathlib import Path

cases = json.loads(Path(__file__).with_name("ConditionCases.json").read_text())
rows = []
for case in cases:
    for mode in ("lax", "strict", "strict2"):
        source = "{% if " + case["condition"] + " %}"
        outcome = case.get("modeOutcomes", {}).get(mode, "output")
        row = {"id": "sp023/" + case["name"] + "/" + mode, "mode": mode,
               "sourceBytes": list(source.encode()), "expected": outcome,
               "expectedCalls": case.get("calls", {})}
        if "trace" in case:
            row["trace"] = case["trace"]
        if "expectedDiagnostics" in case:
            row["expectedDiagnostics"] = case["expectedDiagnostics"]
        if outcome == "output":
            row["expectedBytes"] = list(case["output"].encode())
        rows.append(row)
assert len({row["id"] for row in rows}) == len(rows)
print(json.dumps(rows, sort_keys=True))
