# SPDX-License-Identifier: Apache-2.0
"""Regenerate blog.json and table.json deterministically (seed 42).

Run from any directory: python3 -B Tools/RubyComparison/Fixtures/generate.py
The committed files must stay byte-identical to this script's output.
"""
import json
import random
from pathlib import Path

HERE = Path(__file__).resolve().parent
random.seed(42)
words = ("lorem ipsum dolor sit amet consectetur adipiscing elit sed do eiusmod tempor "
         "incididunt ut labore et dolore magna aliqua swift liquid template engine render").split()


def text(n):
    return " ".join(random.choice(words) for _ in range(n))


authors = [{"id": f"a{i}", "name": f"Author {i}", "email": f"a{i}@example.com"} for i in range(8)]
tags = ["swift", "server", "web", "liquid", "json", "linux", "wasm", "ios"]
posts = []
for i in range(100):
    posts.append({"id": i, "title": text(6).title() + " & <Co>", "slug": f"post-{i}",
                  "date": f"2026-{1 + i % 12:02d}-{1 + i % 28:02d}T10:{i % 60:02d}:00Z",
                  "author": random.choice(authors)["id"], "tags": random.sample(tags, 3),
                  "published": i % 7 != 0, "views": random.randint(0, 100000),
                  "rating": round(random.random() * 5, 2), "excerpt": text(40), "body": text(250)})
site = {"title": "Swift Blog", "url": "https://example.com", "authors": authors, "posts": posts,
        "nav": [{"title": t, "url": f"/{t}/"} for t in tags]}
(HERE / "blog.json").write_text(json.dumps(site))
rows = [{"id": i, "name": text(2), "qty": random.randint(1, 999), "price": round(random.random() * 1000, 2),
         "sku": f"SKU-{i:05d}", "active": i % 3 != 0, "cat": random.choice(tags)} for i in range(1000)]
(HERE / "table.json").write_text(json.dumps({"rows": rows}))
