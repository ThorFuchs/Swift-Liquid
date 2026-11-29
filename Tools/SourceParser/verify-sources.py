#!/usr/bin/env python3
"""Verify exact Swift runtime blobs and authored probe hashes before qualification."""
import hashlib
import json
import subprocess
import sys
from pathlib import Path

if sys.argv[1] == "print":
    repo = Path(sys.argv[2])
    versions = dict(historical="4da3a5d59296b5ecc9002f84883656e559e27879",
                    corrected="b1f674dae639f09a96e5f86c2e9406e0fb9b03f9",
                    integrated="259687e877094f241b1c8dd13d16404f150c1426")
    manifest = {}
    for name, commit in versions.items():
        listing = subprocess.check_output(["git", "-C", str(repo), "ls-tree", "-r", commit, "Sources/Liquid"], text=True)
        files = {}
        for line in listing.splitlines():
            meta, path = line.split("\t")
            _, kind, oid = meta.split()
            assert kind == "blob"
            files[path] = oid
        manifest[name] = dict(commit=commit, files=files)
    manifest["tools"] = {name: hashlib.sha256((repo / "Tools/SourceParser" / name).read_bytes()).hexdigest()
                         for name in ["SourceParser.swift", "SourceParserProbe.swift", "Framing.swift", "PrimaryExpression.swift", "build.sh", "qualify.sh", "CommentBoundaryCases.json"]}
    print(json.dumps(manifest, indent=2))
else:
    manifest = json.loads(Path(sys.argv[2]).read_text())
    roots = dict(zip(["historical", "corrected", "integrated", "tools"], map(Path, sys.argv[3:])))
    for name in ("historical", "corrected", "integrated"):
        root, files = roots[name], manifest[name]["files"]
        found = {str(p.relative_to(root)) for p in (root / "Sources/Liquid").rglob("*") if p.is_file()}
        assert found == set(files), (name, found ^ set(files))
        for path, oid in files.items():
            data = (root / path).read_bytes()
            actual = hashlib.sha1(f"blob {len(data)}\0".encode() + data).hexdigest()
            assert actual == oid, (name, path)
        print(f"{name} {manifest[name]['commit']} {len(files)} exact tracked source blobs")
    for path, digest in manifest["tools"].items():
        assert hashlib.sha256((roots["tools"] / path).read_bytes()).hexdigest() == digest, path
    print(f"{len(manifest['tools'])} exact authored Swift build inputs")
