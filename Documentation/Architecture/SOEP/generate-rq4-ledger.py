#!/usr/bin/env python3
"""Generate or verify the source-bound native expression-charge inventory.

This detects missing charged sites, not missing uncharged Swift operations and
not mathematical proof errors. Source changes require manual reclassification.
"""
import argparse
import hashlib
import json
from pathlib import Path

here = Path(__file__).resolve().parent
root = here.parents[2]
primary = "Tools/SourceParser/PrimaryExpression.swift"
groups = {
    "filter_stage_and_wrapper": [83, 87],
    "recovery_exclamation": [99, 114],
    "digit_root_speculation": [127, 131, 138, 145, 161],
    "recovery_empty_call": [179, 194],
    "recovery_whitespace": [210, 214],
    "terminal_lax_suffix": [227],
    "logical_operator_and_construction": [283, 294, 297],
    "strict_terminal_lexical_scan": [313, 328, 339],
    "strict_suffix_classification": [370, 502, 515],
    "comparison_or_unknown_construction": [379, 382, 396, 399, 419, 422],
    "logical_word_lookahead": [434, 440],
    "strict_contains_operand_lookahead": [461],
    "comparison_operator": [541],
    "fixed_word_lookahead": [554],
    "filter_argument_iteration": [577],
    "range_construction": [697, 698],
    "access_construction": [734, 737],
    "primary_node_construction": [742],
    "quoted_token": [758],
    "numeric_token": [770],
    "identifier_token": [827],
    "following_byte": [832],
    "reader_cursor_advance": [845],
}
mapping = {line: group for group, lines in groups.items() for line in lines}
assert len(mapping) == sum(map(len, groups.values()))
other = {"Tools/SourceParser/SourceParser.swift": {885: "tag_or_assignment_identifier_byte", 893: "header_whitespace_parameterized_phase"},
         "Tools/SourceParser/DirectAssembly.swift": {326: "native_assignment_separator"}}
files = {primary: mapping, **other}
rows = []
hashes = {}
for path, selected in files.items():
    data = (root / path).read_bytes()
    hashes[path] = hashlib.sha256(data).hexdigest()
    lines = data.decode().splitlines()
    if path == primary:
        discovered = {i for i, line in enumerate(lines, 1) if "budget.step(" in line}
        assert discovered == set(selected), (discovered - set(selected), set(selected) - discovered)
    for line, family in sorted(selected.items()):
        code = lines[line - 1].strip()
        assert "budget.step(" in code, (path, line)
        rows.append({"path": path, "line": line, "family": family, "code": code,
                     "phase": "validation" if ".validation" in code else "parameterized" if "step(phase)" in code else "expression"})
result = {"scope": "native direct frontend; all PrimaryExpression budget sites plus native shared header/assignment charges",
          "executableCommit": "b113e6c1d79cc3d2df022634567f783f5fcc5bba", "sourceSHA256": hashes,
          "status": "SOURCE_INVENTORY_NOT_CAPACITY_PROOF", "rows": rows}
output = here / "SOEP-RQ4-EXPRESSION-LEDGER.json"
parser = argparse.ArgumentParser()
parser.add_argument("--write", action="store_true")
args = parser.parse_args()
text = json.dumps(result, indent=2) + "\n"
if args.write:
    output.write_text(text)
else:
    assert output.read_text() == text, "ledger drift"
    print(f"Verified {len(rows)} charged sites and {len(files)} source hashes; proof not mechanically verified")
