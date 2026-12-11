#!/usr/bin/env python3
"""Authored primitive condition cases; source and context are inert JSON data."""
import json

context = {
    "zero": 0, "negative": -3, "emptyString": "", "text": "abc",
    "space": " ", "items": ["a", "b"], "list": [], "object": {},
    "record": {"name": "a"}, "key": "name", "nothing": None,
    "flag": False, "yes": True, "composed": "é", "decomposed": "e\u0301"
}
conditions = [
    ("zero-truth", "zero"), ("negative-truth", "negative"),
    ("empty-string-truth", "emptyString"), ("empty-array-truth", "list"),
    ("empty-object-truth", "object"), ("nil-false", "nothing"),
    ("false-false", "flag"), ("true-true", "yes"),
    ("nil-equal", "nothing == nil"), ("bool-numeric", "yes == 1"),
    ("string-empty", "emptyString == empty"), ("array-empty", "list == empty"),
    ("object-empty", "object == empty"), ("nil-blank", "nothing == blank"),
    ("false-blank", "flag == blank"), ("space-blank", "space == blank"),
    ("string-contains", "text contains 'b'"), ("array-contains", "items contains 'a'"),
    ("array-misses", "items contains 'z'"), ("nested-lookup", "record[key] == 'a'"),
    ("unicode-distinct", "composed == decomposed"), ("integer-order", "negative < zero"),
    ("word-not-operator", "'contains and or' == 'contains and or'")
]
rows=[]
for name, condition in conditions:
    for mode in ("lax", "strict", "strict2"):
        source = "{% if " + condition + " %}"
        rows.append({"id": f"sp023-domain/{name}/{mode}", "mode": mode,
                     "sourceBytes": list(source.encode()), "contextJSON": json.dumps(context, ensure_ascii=False)})
print(json.dumps(rows, sort_keys=True, ensure_ascii=False))
