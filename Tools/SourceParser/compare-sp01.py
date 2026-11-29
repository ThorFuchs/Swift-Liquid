#!/usr/bin/env python3
"""Account for the frozen SP00 identities, experimental policies and paired timings."""
import argparse
import json
import statistics
from collections import Counter
from pathlib import Path

parser = argparse.ArgumentParser()
parser.add_argument("evidence", type=Path)
parser.add_argument("sp00", type=Path)
args = parser.parse_args()
out, prior = args.evidence, args.sp00


def read(path):
    return json.loads(path.read_text())


def write(name, value):
    (out / name).write_text(json.dumps(value, indent=2, ensure_ascii=False) + "\n")


def indexed(rows):
    values = {row["id"]: row for row in rows}
    assert len(values) == len(rows)
    return values


fields = ("phase", "outcome", "bytes", "diagnostics", "inspection", "dependencies", "calls",
          "reason", "line", "column", "ast")


def changes(a, b):
    return [field for field in fields if a.get(field) != b.get(field)]


def disposition(candidate, legacy):
    changed = changes(candidate, legacy)
    if candidate["outcome"] == "unsupported":
        status = "DEFER_UNSUPPORTED_GRAMMAR"
    elif any(n > legacy["calls"].get(name, 0) for name, n in candidate["calls"].items()):
        status = "HOLD_UNAPPROVED_CAPABILITY_TRANSITION"
    elif "outcome" in changed:
        status = "REVIEW_ACCEPTANCE"
    elif {"bytes", "inspection", "dependencies", "calls"}.intersection(changed):
        status = "REVIEW_SEMANTIC_CHANGE"
    elif {"line", "column", "reason", "diagnostics", "phase"}.intersection(changed):
        status = "REVIEW_DIAGNOSTICS"
    elif "ast" in changed:
        status = "REVIEW_AST"
    else:
        status = "SAME_OBSERVED_FIELDS"
    return {"status": status, "fields": changed}


def ruby_disposition(candidate, ruby):
    if candidate["outcome"] == "unsupported":
        return {"status": "DEFER_UNSUPPORTED_GRAMMAR"}
    outcome = "parse-error" if candidate["outcome"] == "syntax" else candidate["outcome"]
    changed = []
    if outcome != ruby["outcome"] or candidate["phase"] != ruby["phase"]:
        changed.append("acceptanceOrPhase")
    if outcome == ruby["outcome"] == "output":
        if candidate["bytes"] != ruby["outputBytes"]:
            changed.append("outputBytes")
        if [e["message"] for e in candidate["diagnostics"]] != [e["message"] for e in ruby["diagnostics"]]:
            changed.append("diagnostics")
    if outcome == ruby["outcome"] == "parse-error":
        changed.append("reviewDiagnosticCoordinatesAndPresentation")
    if candidate["calls"] != ruby["calls"]:
        changed.append("calls")
    return {"status": "REVIEW_RUBY_DIFFERENCE" if changed else "SAME_COMPARED_RUBY_FIELDS", "fields": changed}


platforms = ("macos", "linux")
guard = "slice"
trial = "structural"
pool = {platform: {variant: indexed(read(out / platform / f"compare-{variant}.json"))
                   for variant in (guard, trial)} for platform in platforms}
frozen = indexed(read(prior / "DIFFERENTIAL.json")["rows"])
inputs = indexed(read(out / "inputs.json"))
assert len(frozen) == 1566 and set(inputs) == set(frozen)
assert sum(r["previousByteChanged"] for r in frozen.values()) == 288
assert sum(r["historicalPlatformDifference"] for r in frozen.values()) == 150
expected = {
    "macos": {"REVIEW_ACCEPTANCE_TRANSITION": 293, "REVIEW_DIAGNOSTIC_COMPATIBILITY": 337,
              "REVIEW_AST_PROJECTION": 3, "DEFER_UNSUPPORTED_GRAMMAR": 24},
    "linux": {"REVIEW_ACCEPTANCE_TRANSITION": 146, "REVIEW_DIAGNOSTIC_COMPATIBILITY": 397,
              "REVIEW_AST_PROJECTION": 3, "DEFER_UNSUPPORTED_GRAMMAR": 24},
}
summary = {}
rows = []
for platform in platforms:
    older = Counter(r[platform]["correctedDisposition"] for r in frozen.values())
    assert all(older[field] == count for field, count in expected[platform].items())
    for variant in (guard, trial):
        assert set(pool[platform][variant]) == set(frozen)
    summary[platform] = {"frozenSP00Counts": dict(older), "categories": Counter(),
                         "structuralAgainstC2b": Counter(), "sp00GuardRejectedThenStructuralRestored": []}

for identity, original in frozen.items():
    assert original["sourceBytes"] == inputs[identity]["sourceBytes"] and original["mode"] == inputs[identity]["mode"]
    entry = {"id": identity, "sourceBytes": original["sourceBytes"], "mode": original["mode"],
             "priorBytePrototypeDifference": original["previousByteChanged"],
             "priorPlatformDifference": original["historicalPlatformDifference"],
             "pinnedRuby": original["freshRuby"], "retainedRuby": original["ruby"]}
    for platform in platforms:
        older = original[platform]
        compatible, structural = (pool[platform][variant][identity] for variant in (guard, trial))
        assert all(row["mode"] == original["mode"] for row in (compatible, structural))
        changed_policy = changes(structural, compatible)
        if structural["outcome"] == "unsupported" or compatible["outcome"] == "unsupported":
            cause = "INCOMPLETE_PROJECTION_GRAMMAR"
        elif changed_policy:
            cause = "ISOLATED_ARBITRARY_WORD_GUARD_EFFECT"
        elif changes(compatible, older["slice"]):
            cause = "SP01_FRAMING_PROJECTION_OR_DIAGNOSTIC_EFFECT"
        elif older["correctedDisposition"] != "MATCH_OBSERVED_FIELDS":
            cause = "INHERITED_SP00_DIFFERENCE"
        else:
            cause = "CONSERVES_OBSERVED_FIELDS"
        report = {"historical": older["historical"], "corrected": older["corrected"], "frozenSP00Guard": older["slice"],
                  "frozenSP00Disposition": older["correctedDisposition"], "sp01Guard": compatible, "structural": structural,
                  "category": cause, "structuralVersusSP01Guard": disposition(structural, compatible),
                  "structuralVersusSP00": disposition(structural, older["slice"]),
                  "structuralVersusC2b": disposition(structural, older["corrected"]),
                  "structuralVersusRuby": ruby_disposition(structural, original["freshRuby"])}
        entry[platform] = report
        summary[platform]["categories"][cause] += 1
        summary[platform]["structuralAgainstC2b"][report["structuralVersusC2b"]["status"]] += 1
        if older["corrected"]["outcome"] == "output" and older["slice"]["outcome"] == "syntax" and structural["outcome"] == "output":
            summary[platform]["sp00GuardRejectedThenStructuralRestored"].append(identity)
    rows.append(entry)
write("DISPOSITION-REGISTER.json", {"summary": summary, "rows": rows})

approval_rows = indexed(read(prior / "PORTABLE-POLICY-WITNESSES.json")["rows"])
approval_input = indexed(read(out / "approved-policy-inputs.json"))
assert set(approval_rows) == set(approval_input)
for identity, row in approval_rows.items():
    assert row["sourceBytes"] == approval_input[identity]["sourceBytes"] and row["mode"] == approval_input[identity]["mode"]
approvals = []
for platform in platforms:
    for variant in (guard, trial):
        observed = indexed(read(out / platform / f"approval-{variant}.json"))
        assert set(observed) == set(approval_rows)
        for identity, record in observed.items():
            old = approval_rows[identity]
            assert not set(changes(record, old[platform]["slice"])) - {"ast"}
            claim = old[platform]["slice"]["disposition"] == "HOLD_ACCEPTANCE_OR_CALLBACK_CHANGE"
            approvals.append({"id": identity, "platform": platform, "variant": variant, "mode": old["mode"],
                              "sourceBytes": old["sourceBytes"], "original": old[platform]["slice"], "observed": record,
                              "disposition": "APPROVED_EXACT_SP00_TRANSITION" if claim else "UNCHANGED_CONTROL"})
write("APPROVED-WITNESSES.json", approvals)


def stats(numbers):
    med = statistics.median(numbers)
    mad = statistics.median(abs(x - med) for x in numbers)
    return {"medianMs": med, "madMs": mad, "n": len(numbers), "noisy": mad > med * 0.15}


measurements, calibration = [], {}
for platform in platforms:
    root = out / platform
    timing_start = (root / "benchmark-start.utc").read_text().strip()
    assert (root / "calibration-end.utc").read_text().strip() <= timing_start
    controls = read(root / "controls.json")["rows"]
    assert sum(row["outcome"] == "CancellationError" for row in controls) == 18
    assert sum(row["outcome"] == "parseWork" for row in controls) == 1
    assert any(row["outcome"] == "post-checkpoint race permitted" for row in controls)
    calibration[platform] = {flag: stats([int(p.read_text()) / 1e6 for p in root.glob(f"cal-*-{flag}.external-ns")])
                             for flag in ("clocked", "unclocked")}
    assert all(s["n"] == 7 for s in calibration[platform].values())
    trials = {}
    for file in list(root.glob("bench-*.json")) + list(root.glob("repeat-*/bench-*.json")):
        kind, source_size, ordinal, name = file.stem[6:].rsplit("-", 3)
        assert file.with_suffix(".exit").read_text().strip() == "0"
        assert not file.with_suffix(".stderr").read_text()
        assert int(file.with_suffix(".pid").read_text()) > 0
        trials.setdefault((kind, int(source_size)), {}).setdefault(name, {})[int(ordinal)] = read(file)
    assert len(trials) == 12
    for (kind, size), variants in sorted(trials.items()):
        assert set(variants) == {"historical", "corrected", guard, trial}
        values = {}
        for name, by_run in variants.items():
            samples = [by_run[r] for r in sorted(by_run)]
            assert len(samples) in (7, 14)
            first = samples[0]
            assert all(s["outcome"] == first["outcome"] and s["sourceBytes"] == first["sourceBytes"] for s in samples)
            values[name] = {**stats([s["elapsedNanoseconds"] / 1e6 for s in samples]),
                            "outcome": first["outcome"], "sourceBytes": first["sourceBytes"],
                            "medianPeakRSS": statistics.median(s["maxRSS"] for s in samples), "rssUnit": first["maxRSSUnit"]}
            if name in (guard, trial):
                work = first["work"]
                assert all(s["work"] == work for s in samples)
                assert work[0] == first["sourceBytes"] and work[2] <= first["sourceBytes"]
                assert sum(work) <= 32 * first["sourceBytes"] + 4096
                if name == trial:
                    assert work[2] == 0
                values[name]["scannerAndProjectionWork"] = work
        h = values["historical"]
        assert all(v["sourceBytes"] == h["sourceBytes"] for v in values.values())
        for name in (guard, trial):
            v = values[name]
            v["pairedOutcome"] = v["outcome"] == h["outcome"]
            v["timingTrigger"] = v["medianMs"] > h["medianMs"] * 1.2 and v["medianMs"] - h["medianMs"] > (5 if kind == "ordinary" else 10)
        if kind in ("combining-accepted", "combining-rejected", "dense", "ordinary", "independent"):
            assert all(v["outcome"] == h["outcome"] for v in values.values())
        if kind == "combining":
            assert h["sourceBytes"] == 1000048 and h["outcome"] == "syntax" and values[trial]["outcome"] == "accepted"
        measurements.append({"platform": platform, "workload": kind, "size": size, "variants": values})
write("MEASUREMENTS.json", {"calibration": calibration, "rows": measurements})
print(json.dumps({"summary": summary, "noisy": [f"{r['platform']}/{r['workload']}-{r['size']}" for r in measurements
                                              if any(v["noisy"] for v in r["variants"].values())]}, indent=2))
