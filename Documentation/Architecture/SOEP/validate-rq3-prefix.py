#!/usr/bin/env python3
"""Corroborate source-derived RQ3 charge inequalities on retained observations.

Hooks count before SPBudget.step, so inputs here exclude forced exhaustion and
cancellation. A successful parser outcome is not required: syntax and
unsupported prefixes are retained. The source proof is not established by this
finite check. Call-site line identities bind this script to the RQ1.1 shadow.
"""
import collections
import json
import sys

event_lines = (246, 257, 264, 298, 313, 347, 385, 393, 408, 453, 470, 530)
prewalk_lines = (769, 770, 771, 776, 778)
rows = []
for path in sys.argv[1:]:
    raw = json.load(open(path, encoding="utf-8"))
    rows += raw if isinstance(raw, list) else raw["rows"]
counts = collections.Counter()
maximum = {}
for row in rows:
    charge = row["validation"]
    get = lambda phase, file, line: charge.get(f"charge:{phase}:{file}.swift:{line}", 0)
    n = row["bytes"]
    y = sum(v for k, v in charge.items() if k.startswith("charge:expression:"))
    jc = sum(get("framing", "FrameTape", line) for line in event_lines)
    x = sum(v for k, v in charge.items() if k.startswith("charge:framing:FrameTape.swift:"))
    p = get("validation", "DirectAssembly", 167)
    c = get("validation", "SourceParser", 598)
    pre = sum(get("validation", "SourceParser", line) for line in prewalk_lines)
    validation = sum(v for k, v in charge.items() if k.startswith("charge:validation:"))
    z = validation - get("validation", "SourceParser", 145) - get("validation", "FrameTape", 545) - p - c - pre
    total = sum(v for k, v in charge.items() if k.startswith("charge:"))
    identity = (row["id"], row["mode"])
    for label, left, right in (("event", jc, n), ("part", p, jc), ("framing", x, 10*n),
                               ("condition", c, y), ("validation", z, 3*p+2*y+n+2),
                               ("total", total, 23*n+6*y+5)):
        assert 0 <= left <= right, (identity, label, left, right)
        if label not in maximum or left > maximum[label][0]:
            maximum[label] = (left, right, identity)
    counts["success" if row["status"] == "success" else "other"] += 1
print(json.dumps({"rows": len(rows), "statusFamilies": counts, "maxima": maximum,
                  "scope": "finite syntax/unsupported prefixes, not forced exhaustion/cancellation; not a universal proof"}, sort_keys=True))
