#!/usr/bin/env python3
"""Identity-bound analysis of the experimental slice and preserved reference observations."""
import json
import statistics
import sys
from collections import Counter
from pathlib import Path

out, prior, repository = map(Path, sys.argv[1:4])
def read(path):
    return json.loads(path.read_text())
def write(path, value):
    path.write_text(json.dumps(value, indent=2, ensure_ascii=False) + "\n")
def indexed(rows):
    result = {r["id"]: r for r in rows}
    assert len(result) == len(rows)
    return result

inputs = indexed(read(out / "inputs.json"))
old = indexed(read(prior / "SL21-02C2b3/FINAL-CROSS-PLATFORM.json")["rows"])
old_byte = indexed(read(prior / "SL21-02C2b2/identity-comparison-with-ruby.json")["rows"])
assert len(inputs) == 1566 and len(old) == 1353
assert sum(row["byteChanged"] for row in old_byte.values()) == 288
assert sum(row["preexistingPlatformDifference"] for row in old.values()) == 150

reference = {}
for path in sorted((repository / "Tools/QuotedStringRawTests/Tests/QuotedStringRawTests/Fixtures").glob("*.json")):
    fixture = read(path)
    assert fixture["referenceVersion"] == "5.14.0"
    for ordinal, entry in enumerate(fixture["cases"]):
        reference[f"quoted/{path.stem}/{ordinal}/{entry['mode']}"] = entry
assert len(reference) == 171

def differences(a, b):
    keys = ("phase", "outcome", "bytes", "diagnostics", "inspection", "dependencies", "calls",
            "reason", "line", "column", "ast")
    return [key for key in keys if a.get(key) != b.get(key)]

def disposition(observed, oracle, changed):
    if observed["outcome"] == "unsupported":
        return "DEFER_UNSUPPORTED_GRAMMAR"
    if any(n > oracle["calls"].get(k, 0) for k, n in observed["calls"].items()):
        return "HOLD_ACCEPTANCE_OR_CALLBACK_CHANGE"
    if "outcome" in changed:
        return "REVIEW_ACCEPTANCE_TRANSITION"
    if "bytes" in changed or "inspection" in changed or "dependencies" in changed or "calls" in changed:
        return "HOLD_SEMANTIC_OR_OWNERSHIP_CHANGE"
    if any(k in changed for k in ("reason", "line", "column", "diagnostics", "phase")):
        return "REVIEW_DIAGNOSTIC_COMPATIBILITY"
    if "ast" in changed:
        return "REVIEW_AST_PROJECTION"
    return "MATCH_OBSERVED_FIELDS"

def ruby_difference(observed, ruby):
    if "status" in ruby:
        return ruby["status"]
    if observed["outcome"] == "unsupported":
        return "DEFER_UNSUPPORTED_GRAMMAR"
    ruby_output = ruby.get("outputBytes")
    if observed["outcome"] == "output" and ruby_output is not None:
        return "RAW_OUTPUT_EQUAL" if observed["bytes"] == ruby_output else "REVIEW_RUBY_OUTPUT_CHANGE"
    if observed["outcome"] == "syntax" and (ruby.get("parse") == "syntax" or ruby.get("outcome") == "parse-error"):
        return "REVIEW_RUBY_DIAGNOSTIC_FIELDS"
    return "REVIEW_RUBY_PHASE_OR_ACCEPTANCE"

platforms = {}
authored = {"unicode-text": "Aλ😀\\nB", "literal": "a\\n😀", "property": "H", "pipeline": "SWIFT!",
            "assign": "λ", "nested-comment": "AB",
            "raw": "A{{ h.v | review_probe }}{% render 'p' %}B",
            "liquid": "👩‍🚀\r\nλ", "template-trim": "AλB",
            "name-data": "}} {% render 'p' %} {{ h.v | review_probe }}F"}
for platform in ("macos", "linux"):
    root = out / platform
    observations = {variant: indexed(read(root / f"compare-{variant}.json"))
                    for variant in ("historical", "corrected", "slice")}
    for index in observations.values():
        assert set(index) == set(inputs)
    control = read(root / "controls.json")["rows"]
    cancellation = [r for r in control if r.get("outcome") == "CancellationError"]
    assert len(cancellation) == 18 and len({(r["mode"], r["phase"]) for r in cancellation}) == 18
    platforms[platform] = observations
    for identity, observed in observations["slice"].items():
        assert observed["outcome"] in ("output", "syntax", "unsupported")
        if identity.startswith("authored/"):
            case = identity.split("/")[1]
            if case in authored:
                assert observed["outcome"] == "output", (identity, observed)
                assert bytes(observed["bytes"]).decode() == authored[case], (identity, observed)
            elif case.startswith("unsupported-"):
                assert observed["outcome"] == "unsupported", identity
            else:
                assert observed["outcome"] == "syntax" and not observed["calls"], identity

ruby_run = read(out / "ruby-comparison.json")
assert ruby_run["version"] == "5.14.0"
ruby_fresh = indexed(ruby_run["rows"])
assert set(ruby_fresh) == set(inputs) | {r["id"] for r in read(out / "policy/inputs.json")}

rows = []
for identity, source in inputs.items():
    prior_row = old.get(identity, {})
    ruby = reference.get(identity, prior_row.get("rubyReference", {"status": "not-executed"}))
    row = {**source, "ruby": ruby, "freshRuby": ruby_fresh[identity],
           "previousByteChanged": old_byte.get(identity, {}).get("byteChanged", False),
           "historicalPlatformDifference": prior_row.get("preexistingPlatformDifference", False)}
    for platform, observations in platforms.items():
        record = {v: x[identity] for v, x in observations.items()}
        slice_row = record["slice"]
        assert all(x["mode"] == source["mode"] for x in record.values())
        for variant in ("historical", "corrected"):
            changed = differences(slice_row, record[variant])
            record[f"{variant}Changes"] = changed
            record[f"{variant}Disposition"] = disposition(slice_row, record[variant], changed)
        record["rubyDisposition"] = ruby_difference(slice_row, ruby)
        record["freshRubyDisposition"] = ruby_difference(slice_row, ruby_fresh[identity])
        row[platform] = record
    rows.append(row)
counts = {plat: dict(Counter(r[plat]["correctedDisposition"] for r in rows)) for plat in platforms}
write(out / "DIFFERENTIAL.json", {"counts": counts, "rows": rows})
print("Differential dispositions against corrected C2b", counts)

policy = indexed(read(out / "policy/inputs.json"))
policy_result = []
for identity, source in policy.items():
    item = {**source, "ruby": ruby_fresh[identity]}
    for platform in platforms:
        observations = {variant: indexed(read(out / "policy" / platform / f"{variant}.json"))[identity]
                        for variant in ("historical", "corrected", "slice")}
        observed = observations["slice"]
        assert observed["outcome"] == "output"
        expected = {} if "shield" in identity else {"host": 1, "filter": 1}
        assert observed["calls"] == expected
        if expected:
            comments = [f for f in observed["frames"] if f["kind"] == "comment"]
            outputs = [f for f in observed["frames"] if f["kind"] == "output"]
            assert len(comments) == len(outputs) == 1
            assert comments[0]["span"][1] == outputs[0]["span"][0]
        observed["disposition"] = disposition(observed, observations["corrected"],
                                               differences(observed, observations["corrected"]))
        item[platform] = observations
    policy_result.append(item)
write(out / "PORTABLE-POLICY-WITNESSES.json", {"rows": policy_result})


def series(values):
    median = statistics.median(values)
    mad = statistics.median(abs(value - median) for value in values)
    return {"medianMs": median, "madMs": mad, "noisy": mad > median * 0.15, "n": len(values)}

measurements = []
calibration = {}
for platform in platforms:
    root = out / platform
    before = (root / "calibration-start.utc").read_text().strip()
    after = (root / "calibration-end.utc").read_text().strip()
    assert before <= after <= (root / "benchmark-start.utc").read_text().strip()
    cal = {}
    for flag in ("clocked", "unclocked"):
        paths = sorted(root.glob(f"cal-*-{flag}.json"))
        assert len(paths) == 7
        assert all(read(p)["sourceBytes"] == 1000048 and read(p)["outcome"] == "syntax" for p in paths)
        cal[flag] = series([int(p.with_suffix(".external-ns").read_text()) / 1e6 for p in paths])
    cal["differencePercent"] = 100 * (cal["clocked"]["medianMs"] / cal["unclocked"]["medianMs"] - 1)
    calibration[platform] = cal
    trials = {}
    files = list(root.glob("bench-*.json"))
    if platform == "linux":
        files.extend((out / "dense-repeat").glob("bench-*.json"))
    for file in files:
        workload, size, ordinal, variant = file.stem[6:].rsplit("-", 3)
        assert file.with_suffix(".exit").read_text().strip() == "0"
        assert not file.with_suffix(".stderr").read_text()
        assert int(file.with_suffix(".pid").read_text()) > 0
        trials.setdefault((workload, int(size)), {}).setdefault(variant, {})[ordinal] = read(file)
    assert len(trials) == 11
    for (workload, size), variants in sorted(trials.items()):
        variant_stats = {}
        for name, by_round in variants.items():
            obs = list(by_round.values())
            assert len(obs) >= 7
            assert len({x["sourceBytes"] for x in obs}) == 1 and len({x["outcome"] for x in obs}) == 1
            variant_stats[name] = {
                **series([x["elapsedNanoseconds"] / 1e6 for x in obs]),
                "phase": obs[0]["outcome"], "sourceBytes": obs[0]["sourceBytes"],
                "medianPeakRSS": statistics.median(x["maxRSS"] for x in obs), "rssUnit": obs[0]["maxRSSUnit"],
            }
            if len(obs) == 14:
                initial = [x["elapsedNanoseconds"] / 1e6 for k, x in by_round.items() if int(k) < 7]
                repeated = [x["elapsedNanoseconds"] / 1e6 for k, x in by_round.items() if int(k) >= 7]
                variant_stats[name]["originalSeries"] = series(initial)
                variant_stats[name]["repeatSeries"] = series(repeated)
            if name == "slice" and "work" in obs[0]:
                assert all(x["work"] == obs[0]["work"] for x in obs)
                variant_stats[name]["work"] = obs[0]["work"]
        h, c = variant_stats["historical"], variant_stats["slice"]
        assert h["sourceBytes"] == c["sourceBytes"]
        if workload == "dense":
            assert c["work"][0] == c["sourceBytes"] and c["work"][2] == 3 * size
            assert c["work"][1] <= c["sourceBytes"]
        timing_trigger = c["medianMs"] > 1.2 * h["medianMs"] and c["medianMs"] - h["medianMs"] > (5 if workload == "ordinary" else 10)
        measurements.append({"platform": platform, "workload": workload, "size": size, "variants": variant_stats,
                             "phaseEquivalent": h["phase"] == c["phase"], "materialTimingTrigger": timing_trigger})
write(out / "MEASUREMENTS.json", {"calibration": calibration, "rows": measurements})
print("Calibration", calibration)
for row in measurements:
    summary = {name: (round(v["medianMs"], 3), v["phase"], v["noisy"]) for name, v in row["variants"].items()}
    print(row["platform"], row["workload"], row["size"], summary, "material trigger", row["materialTimingTrigger"])
