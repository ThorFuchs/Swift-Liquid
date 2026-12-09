#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0
"""One-tree focused development replay, not production/release qualification."""
import argparse
import collections
import hashlib
import json
import os
from pathlib import Path
import re
import shutil
import signal
import subprocess
import sys
import tarfile
import time

TOOLS = "Tools/SourceParser/"
FIXTURE = "Tests/LiquidTests/Fixtures/AssignmentTargetCases.json"
FAMILIES = (
    ("FrameTapeControls", None, None),
    ("LeafGrammarControls", 125, "SP03.2A focused development only"),
    ("MixedBlockControls", 136, "SP03.2B focused development only"),
    ("CaseIterationControls", 226, "SP03.3 focused development only"),
    ("CompositionGrammarControls", 161, "SP03.4 focused development only"),
    ("SystemProfileControls", 145, "SP03.5A focused development only"),
    ("AssignmentGrammarControls", 155, "SP03.5B1 assignment target admission only"),
    ("AssignmentRHSControls", 77, "SP03.5B2A bounded assignment RHS recovery only"),
    ("OutputCaptureControls", 80, "SP03.5B2B bounded output echo and numeric capture only"),
    ("FilterGrammarControls", 77, "SP03.5B3A bounded filter grammar and leading dash only"),
    ("LookupGrammarControls", 61, "SP03.5B3B bounded terminal lookup grammar only"),
    ("FilterLexicalControls", 105, "SP03.5B3C3 conditional terminal quote ownership successor"),
)
EXPECTED = sum(count or 0 for _, count, _ in FAMILIES)


class Hold(Exception):
    pass


def require(condition, message):
    if not condition:
        raise Hold(message)


def write_json(path, value):
    path.write_text(json.dumps(value, indent=2, sort_keys=True, ensure_ascii=False) + "\n", encoding="utf-8")


def sha256(path):
    digest = hashlib.sha256()
    with path.open("rb") as stream:
        for chunk in iter(lambda: stream.read(1024 * 1024), b""):
            digest.update(chunk)
    return digest.hexdigest()


def git(root, *args):
    return subprocess.check_output(["git", "-C", str(root), *args])


def snapshot(root):
    head = git(root, "rev-parse", "HEAD").decode().strip()
    tree = git(root, "rev-parse", "HEAD^{tree}").decode().strip()
    dirty = git(root, "status", "--porcelain=v1", "--untracked-files=all").decode()
    require(not dirty, "Dirty checkout: " + dirty[:4000])
    algorithm = git(root, "rev-parse", "--show-object-format").decode().strip()
    require(algorithm in ("sha1", "sha256"), "Unknown Git object format")
    selected = {TOOLS + name for name in (
        "SourceParser.swift", "Framing.swift", "PrimaryExpression.swift", "FrameTape.swift",
        "DirectAssembly.swift", "build-frame-tape.sh", "replay-focused.py",
    )} | {TOOLS + name + ".swift" for name, _, _ in FAMILIES} | {FIXTURE, "Package.swift"}
    listing = git(root, "ls-tree", "-r", "-z", head, "--", "Sources/Liquid", *sorted(selected))
    manifest = {}
    for entry in listing.split(b"\0"):
        if not entry:
            continue
        meta, name = entry.split(b"\t", 1)
        mode, kind, oid = meta.decode().split()
        name = name.decode("utf-8")
        if name not in selected and not (name.startswith("Sources/Liquid/") and name.endswith(".swift")):
            continue
        path = root / name
        require(kind == "blob" and mode in ("100644", "100755") and path.is_file() and
                path.resolve() == path, "Nonregular build input: " + name)
        data = path.read_bytes()
        blob = hashlib.new(algorithm, ("blob %d\0" % len(data)).encode() + data).hexdigest()
        require(blob == oid, "Working bytes differ from Git object: " + name)
        manifest[name] = {"gitBlob": oid, "sha256": hashlib.sha256(data).hexdigest(), "mode": mode}
    require(selected <= set(manifest), "Missing pinned build inputs: " + str(sorted(selected - set(manifest))))
    swift_paths = {name for name in manifest if name.startswith("Sources/Liquid/")}
    actual = {p.relative_to(root).as_posix() for p in (root / "Sources/Liquid").rglob("*.swift")}
    require(swift_paths and actual == swift_paths, "Swift input inventory differs: " + str(sorted(actual ^ swift_paths)))
    swiftc = shutil.which("swiftc")
    require(swiftc is not None, "swiftc not found")
    version = subprocess.check_output([swiftc, "--version"], stderr=subprocess.STDOUT).decode().strip()
    return {"head": head, "tree": tree, "clean": True, "swiftc": swiftc,
            "swiftVersion": version, "platform": list(os.uname()),
            "toolchainEnvironment": {k: os.environ.get(k) for k in ("DEVELOPER_DIR", "TOOLCHAINS", "SDKROOT")},
            "inputs": manifest}


def execute(command, cwd, folder, phase, timeout):
    write_json(folder / (phase + ".command.json"), command)
    started = time.monotonic()
    timed_out = False
    with (folder / (phase + ".stdout")).open("wb") as stdout, (folder / (phase + ".stderr")).open("wb") as stderr:
        process = subprocess.Popen(command, cwd=cwd, stdout=stdout, stderr=stderr, start_new_session=True)
        try:
            code = process.wait(timeout=timeout)
        except (subprocess.TimeoutExpired, KeyboardInterrupt) as error:
            timed_out = isinstance(error, subprocess.TimeoutExpired)
            try:
                os.killpg(process.pid, signal.SIGKILL)
            except ProcessLookupError:
                pass
            code = process.wait()
            if not timed_out:
                raise
    (folder / (phase + ".exit")).write_text(str(code) + "\n")
    return {"exit": code, "timeout": timed_out, "seconds": round(time.monotonic() - started, 3)}


def classify(row):
    old, new = row.get("legacyReason"), row.get("nativeReason")
    if row.get("legacyRoute") is not None:
        return "nativeOnly"
    if old is None and new is None:
        return "noReasonPairReported"
    if not isinstance(old, str) or not isinstance(new, str):
        return "incompleteReasonPair"
    if new.startswith("experimental unsupported:"):
        return "experimentalUnsupported"
    if new.startswith("experimental framing syntax:"):
        return "experimentalFramingSyntax"
    return "exactReason" if old == new else "differentReason"


def validate_json(raw, count, scope):
    result = json.loads(raw)
    require(isinstance(result, dict) and result.get("scope") == scope, "Wrong receipt scope")
    rows = result.get("rows")
    require(isinstance(rows, list) and len(rows) == count, "Wrong row inventory")
    keys = set()
    modes = collections.Counter()
    counts = collections.Counter()
    reasons = collections.Counter()
    for row in rows:
        require(isinstance(row, dict), "Nonobject observation")
        identifier, mode, status = row.get("id"), row.get("mode"), row.get("status")
        require(isinstance(identifier, str) and identifier and mode in ("lax", "strict", "strict2"), "Invalid observation identity")
        key = (identifier, mode)
        require(key not in keys, "Duplicate observation: " + repr(key))
        keys.add(key)
        require(status in ("passed", "failed"), "Unexpected status: " + repr(status))
        modes[mode] += 1
        counts[status] += 1
        reasons[classify(row)] += 1
    for name, value in (("total", count), ("passed", counts["passed"]), ("failed", counts["failed"])):
        require(type(result.get(name)) is int and result[name] == value, "Receipt counter mismatch: " + name)
    return {"observed": count, "passed": counts["passed"], "failed": counts["failed"],
            "modes": dict(modes), "diagnosticClasses": dict(reasons)}, rows


def validate_frame_tape(raw):
    lines = raw.splitlines()
    markers = [line for line in lines if line.startswith("frame-tape-controls-ok")]
    require(len(markers) == 1 and lines[-1] == markers[0] and
            re.fullmatch(r"frame-tape-controls-ok size=[1-9][0-9]* stride=[1-9][0-9]* alignment=[1-9][0-9]*", markers[0]),
            "Missing or malformed FrameTape completion marker")
    return markers[0]


def package(out):
    files = sorted(p for p in out.iterdir() if p.is_file())
    for name, _, _ in FAMILIES:
        folder = out / name
        if folder.is_dir():
            files.extend(sorted(p for p in folder.iterdir() if p.is_file() and p.name != "controls"))
    manifest = {p.relative_to(out).as_posix(): {"sha256": sha256(p), "bytes": p.stat().st_size} for p in files}
    write_json(out / "receipt-manifest.json", manifest)
    files.append(out / "receipt-manifest.json")
    with tarfile.open(out / "replay-evidence.tar.gz", "w:gz") as archive:
        for path in files:
            archive.add(path, arcname=path.relative_to(out).as_posix(), recursive=False)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("root", type=Path)
    parser.add_argument("out", type=Path)
    parser.add_argument("--expect-head", required=True)
    parser.add_argument("--expect-tree", required=True)
    parser.add_argument("--build-timeout", type=int, default=1800)
    parser.add_argument("--run-timeout", type=int, default=300)
    args = parser.parse_args()
    root, out = args.root.resolve(), args.out.resolve()
    require(root == Path(git(root, "rev-parse", "--show-toplevel").decode().strip()).resolve(), "Root must be checkout root")
    require(out != root and root not in out.parents, "Output must be outside the checkout")
    require(args.build_timeout > 0 and args.run_timeout > 0, "Timeouts must be positive")
    out.mkdir(parents=True, exist_ok=False)
    summary = {"status": "HOLD", "scope": "SP03.5R focused development replay only",
               "expectedHead": args.expect_head, "expectedTree": args.expect_tree,
               "expectedObservations": EXPECTED, "families": [], "blockers": []}
    ledger = []
    try:
        baseline = snapshot(root)
        write_json(out / "custody-before.json", baseline)
        require(baseline["head"] == args.expect_head and baseline["tree"] == args.expect_tree, "Wrong replay commit/tree")
        summary.update({k: baseline[k] for k in ("head", "tree", "swiftVersion", "swiftc")})
        summary["inputCount"] = len(baseline["inputs"])
        summary["custodySHA256"] = sha256(out / "custody-before.json")
        for name, count, scope in FAMILIES:
            print("Replay " + name, flush=True)
            folder = out / name
            folder.mkdir()
            record = {"family": name, "expected": count, "status": "HOLD"}
            summary["families"].append(record)
            require(snapshot(root) == baseline, "Custody changed before " + name)
            build = execute(["bash", str(root / (TOOLS + "build-frame-tape.sh")), str(root), str(folder), name],
                            root, folder, "build-driver", args.build_timeout)
            record["build"] = build
            require(snapshot(root) == baseline, "Custody changed during build of " + name)
            binary = folder / "controls"
            if build["exit"] != 0 or build["timeout"] or not binary.is_file() or not os.access(binary, os.X_OK):
                record["error"] = "Build failed or no executable"
                continue
            record["binarySHA256"] = sha256(binary)
            command = [str(binary)] + ([str(root / FIXTURE)] if name == "AssignmentGrammarControls" else [])
            run = execute(command, root, folder, "run", args.run_timeout)
            record["run"] = run
            require(snapshot(root) == baseline, "Custody changed during run of " + name)
            require(sha256(binary) == record["binarySHA256"], "Binary changed during run of " + name)
            try:
                raw = (folder / "run.stdout").read_text(encoding="utf-8")
                if count is None:
                    record["completionMarker"] = validate_frame_tape(raw)
                else:
                    metrics, rows = validate_json(raw, count, scope)
                    record.update(metrics)
                    for row in rows:
                        category = classify(row)
                        if category != "noReasonPairReported" or row["status"] != "passed":
                            ledger.append({"family": name, "category": category, **row})
                require(run["exit"] == 0 and not run["timeout"] and not record.get("failed", 0), "Nonzero exit, timeout or failed observation")
                record["status"] = "PASS"
            except (Hold, ValueError, UnicodeError) as error:
                record["error"] = str(error)
        final = snapshot(root)
        write_json(out / "custody-after.json", final)
        require(final == baseline, "Final custody differs")
        summary["custodyMatch"] = True
    except (Exception, KeyboardInterrupt) as error:
        summary["blockers"].append(type(error).__name__ + ": " + str(error))
    for field in ("observed", "passed", "failed"):
        summary[field] = sum(row.get(field, 0) for row in summary["families"])
    summary["unobserved"] = EXPECTED - summary["observed"]
    summary["diagnosticClasses"] = dict(sum((collections.Counter(row.get("diagnosticClasses", {})) for row in summary["families"]), collections.Counter()))
    summary["allFamiliesPassed"] = len(summary["families"]) == len(FAMILIES) and all(row["status"] == "PASS" for row in summary["families"])
    if not summary["blockers"] and summary.get("custodyMatch") and summary["allFamiliesPassed"] and summary["passed"] == EXPECTED:
        summary["status"] = "PASS_FOCUSED_DEVELOPMENT_ONLY"
    write_json(out / "diagnostic-ledger.json", ledger)
    code = 0 if summary["status"] == "PASS_FOCUSED_DEVELOPMENT_ONLY" else 1
    write_json(out / "replay-summary.json", summary)
    (out / "replay.exit").write_text(str(code) + "\n")
    try:
        package(out)
    except Exception as error:
        summary["status"] = "HOLD"
        summary["blockers"].append("Evidence packaging: " + str(error))
        write_json(out / "replay-summary.json", summary)
        (out / "replay.exit").write_text("1\n")
        (out / "replay-evidence.tar.gz").unlink(missing_ok=True)
        code = 1
    print(json.dumps({k: summary[k] for k in ("status", "expectedObservations", "observed", "passed", "failed", "unobserved", "allFamiliesPassed", "blockers")}, indent=2))
    print("Receipts: " + str(out))
    return code


if __name__ == "__main__":
    try:
        sys.exit(main())
    except (Hold, OSError, subprocess.SubprocessError) as error:
        print("HOLD: " + str(error), file=sys.stderr)
        sys.exit(1)
