#!/usr/bin/env python3
"""Validate RQ2 source binding and ledger preservation, not the proof itself."""
import hashlib
import json
from pathlib import Path

here = Path(__file__).resolve().parent
root = here.parents[2]
old = json.loads((here / "SOEP-RQ11-PRODUCTION-LEDGER.json").read_text())
new = json.loads((here / "SOEP-RQ2-OBLIGATIONS.json").read_text())
assert new["status"] == "RESIDUAL_COMPOSITION_OPEN"
assert new["rows"] == old["rows"], "predecessor production dispositions changed"
assert new["executableCommit"] == old["sourceCommit"]
assert new["executableTree"] == old["sourceTree"]
ids = [row["id"] for row in new["rows"]]
assert len(ids) == len(set(ids)) == 32
obligations = new["residualObligations"]
assert len({item["id"] for item in obligations}) == len(obligations) == 3
for item in obligations:
    assert set(item["families"]).issubset(ids)
    assert item["required"] and item["terms"]
for path, digest in new["sourceSHA256"].items():
    actual = hashlib.sha256((root / path).read_bytes()).hexdigest()
    assert actual == digest, f"source drift: {path}"
print("RQ2 source hashes, 32 retained rows and three residual obligations verified; mathematical proof not checked")
