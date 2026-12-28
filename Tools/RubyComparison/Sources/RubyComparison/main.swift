// SPDX-License-Identifier: Apache-2.0
// Swift side of the Swift-Liquid/Ruby Liquid comparison. Started by
// Scripts/compare_with_ruby.py from a release build.
//
//   RubyComparison <Workloads.json> <Fixtures dir> <output dir> <samples> <warmup>
//
// Prints one JSON document; writes each workload's rendered output to the
// output directory so the driver can compare bytes with the Ruby runner.
import Foundation
import Liquid

struct Failure: Error, CustomStringConvertible { let description: String }

let arguments = CommandLine.arguments
guard arguments.count == 6, let samples = Int(arguments[4]), let warmup = Int(arguments[5]) else {
    throw Failure(description: "usage: RubyComparison <Workloads.json> <fixtures> <output> <samples> <warmup>")
}
let fixtures = URL(fileURLWithPath: arguments[2])
let output = URL(fileURLWithPath: arguments[3])
let spec = try JSONSerialization.jsonObject(with: Data(contentsOf: URL(fileURLWithPath: arguments[1]))) as? [String: Any] ?? [:]

func text(_ name: String) throws -> String { try String(contentsOf: fixtures.appending(path: name), encoding: .utf8) }
func source(_ entry: [String: Any]) throws -> String {
    if let inline = entry["source"] as? String { return inline }
    guard let file = entry["file"] as? String else { throw Failure(description: "workload without source") }
    return try text(file)
}
func data(_ entry: [String: Any]) throws -> LiquidObject {
    let json: String
    if let file = entry["dataFile"] as? String { json = try text(file) }
    else { json = String(decoding: try JSONSerialization.data(withJSONObject: entry["data"] ?? [:]), as: UTF8.self) }
    guard case .object(let object) = try LiquidValue(parsing: json) else { throw Failure(description: "data must be an object") }
    if let key = entry["dataKey"] as? String { return [key: .object(object)] }
    return object
}

// Same contract as the Ruby runner's HostLabel filter.
let hostLabel = LiquidFilter("host_label") { value, positional, named in
    guard case .string(let input) = value, case .string(let prefix) = positional.first,
          case .string(let suffix) = named["suffix"] else { throw LiquidCallbackFailure("host_label expects strings") }
    return .string(prefix + input + suffix)
}
let limits = LiquidLimits.site
let engine = try LiquidEngine(filters: [hostLabel], limits: limits)
let partials = try (spec["partials"] as? [String: [String: Any]] ?? [:]).mapValues { try LiquidTemplate(source($0), limits: limits) }
let workloads = try (spec["workloads"] as? [[String: Any]] ?? []).map { entry in
    (name: entry["name"] as? String ?? "", source: try source(entry), data: try data(entry), iterations: entry["iterations"] as? Int ?? 1)
}

let clock = ContinuousClock()
func microseconds(_ duration: Duration) -> Double {
    Double(duration.components.seconds) * 1e6 + Double(duration.components.attoseconds) / 1e12
}
/// Microseconds per iteration for each timed sample.
func measure(_ iterations: Int, _ body: () async throws -> Void) async rethrows -> [Double] {
    for _ in 0..<warmup { try await body() }
    var timings: [Double] = []
    for _ in 0..<samples {
        let start = clock.now
        for _ in 0..<iterations { try await body() }
        timings.append(microseconds(clock.now - start) / Double(iterations))
    }
    return timings
}

// Measured off the main actor, like a server request handler; a MainActor
// caller would add an executor hop to every awaited render.
let document = try await Task.detached { () async throws -> Data in
    var results: [String: Any] = [:]
    for workload in workloads {
        let template = try LiquidTemplate(workload.source, limits: limits)
        let rendered = try await engine.render(template, context: workload.data, templates: partials)
        try Data(rendered.utf8).write(to: output.appending(path: workload.name + ".out"))
        results[workload.name] = [
            "iterations": workload.iterations,
            "parse_us": try await measure(workload.iterations) { _ = try LiquidTemplate(workload.source, limits: limits) },
            "render_us": try await measure(workload.iterations) {
                _ = try await engine.render(template, context: workload.data, templates: partials)
            },
            "parse_render_us": try await measure(workload.iterations) {
                _ = try await engine.render(try LiquidTemplate(workload.source, limits: limits), context: workload.data, templates: partials)
            },
        ]
    }
    return try JSONSerialization.data(withJSONObject: ["engine": "swift", "results": results], options: [.sortedKeys])
}.value
print(String(decoding: document, as: UTF8.self))
