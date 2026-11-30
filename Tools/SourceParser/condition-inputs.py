#!/usr/bin/env python3
import json
from pathlib import Path

cases = json.loads(Path(__file__).with_name("ConditionCases.json").read_text())
rows = []
for case in cases:
    for mode in ("lax", "strict", "strict2"):
        source = "{% if " + case["condition"] + " %}"
        rows.append({"id": "sp023/" + case["name"] + "/" + mode, "mode": mode,
                     "sourceBytes": list(source.encode()), "expected": "output",
                     "expectedBytes": list(case["output"].encode()), "expectedCalls": {}})
assert len({row["id"] for row in rows}) == len(rows)
print(json.dumps(rows, sort_keys=True))
