// SPDX-License-Identifier: Apache-2.0
import JSON

// JSON projections of the reports that the `liquid` CLI writes. Each projection
// reproduces the CLI's 3.0 document: the same keys, values and nesting, with members
// in ascending Unicode scalar order, which is the order the 3.0 CLI wrote for these
// ASCII schemas. `Documentation/Schemas/dependencies-v1.json` describes the dependency
// document. Integers keep their decimal spelling, so a writer with the `.preserved`
// number style prints them as 3.0 did.

private func object(_ members: [(String, JSON)]) throws -> JSON {
    .object(try JSONObject(members: members.map { JSONMember($0.0, value: $0.1) }))
}

private func strings(_ values: [String]) -> JSON { .array(values.map(JSON.string)) }

extension LiquidTemplateInspection {
    /// The inspection document that `liquid inspect --format json` writes (schema version 1).
    ///
    /// - Throws: `JSONFailure` when the document exceeds Swift-JSON's balanced limits.
    public var json: JSON {
        get throws {
            try object([("filterNames", strings(filterNames)), ("hasDynamicPartials", .boolean(hasDynamicPartials)),
                        ("literalPartialNames", strings(literalPartialNames)), ("schemaVersion", 1),
                        ("variableRoots", strings(variableRoots))])
        }
    }

    /// The inspection fields without a schema version, as nested in dependency documents.
    var dependencyNodeJSON: JSON {
        get throws {
            try object([("filterNames", strings(filterNames)), ("hasDynamicPartials", .boolean(hasDynamicPartials)),
                        ("literalPartialNames", strings(literalPartialNames)), ("variableRoots", strings(variableRoots))])
        }
    }
}

extension LiquidDependencyNodeID {
    /// The node identity as written in dependency documents: `{"kind":"root"}` or
    /// `{"kind":"partial","name":…}`.
    ///
    /// - Throws: `JSONFailure` when the name exceeds Swift-JSON's balanced limits.
    public var json: JSON {
        get throws {
            switch self {
            case .root: try object([("kind", "root")])
            case .partial(let name): try object([("kind", "partial"), ("name", .string(name))])
            }
        }
    }
}

extension LiquidDependencyEdge {
    /// The edge as written in dependency documents; an unresolved edge has a `null`
    /// `resolvedName`.
    ///
    /// - Throws: `JSONFailure` when a name exceeds Swift-JSON's balanced limits.
    public var json: JSON {
        get throws {
            try object([("origin", origin.json), ("requestedName", .string(requestedName)),
                        ("resolvedName", resolvedName.map(JSON.string) ?? .null)])
        }
    }
}

extension LiquidDependencyInspection {
    /// The `liquid.dependencies` document (schema version 1) that
    /// `liquid dependencies --format json` writes.
    ///
    /// - Throws: `JSONFailure` when the document exceeds Swift-JSON's balanced limits.
    public var json: JSON {
        get throws {
            try object([
                ("cycles", .array(try cycles.map { .array(try $0.map { try $0.json }) })),
                ("dynamicReferences", .array(try dynamicReferences.map { try $0.json })),
                ("edges", .array(try edges.map { try $0.json })),
                ("kind", "liquid.dependencies"),
                ("missingReferences", .array(try missingReferences.map { try $0.json })),
                ("nodes", .array(try nodes.map { node in
                    try object([("id", node.id.json), ("inspection", node.inspection.dependencyNodeJSON)])
                })),
                ("schemaVersion", 1),
            ])
        }
    }
}

extension LiquidRenderMetrics {
    /// The metrics document (schema version 1) that `liquid render --metrics` writes.
    ///
    /// Durations are whole nanoseconds; `parseNanoseconds` is `null` when parsing was
    /// not measured.
    /// - Throws: ``LiquidError/invalidValue(_:)`` when a duration is negative or exceeds
    ///   `Int64` nanoseconds, or `JSONFailure` for Swift-JSON limits.
    public var json: JSON {
        get throws {
            func nanoseconds(_ duration: Duration) throws -> JSON {
                let components = duration.components
                let (seconds, multiplied) = components.seconds.multipliedReportingOverflow(by: 1_000_000_000)
                let (total, added) = seconds.addingReportingOverflow(components.attoseconds / 1_000_000_000)
                guard !multiplied, !added, total >= 0 else {
                    throw LiquidError.invalidValue("Metric duration exceeds nonnegative Int64 nanoseconds")
                }
                return .number(try LiquidJSONConversion.integerNumber(total))
            }
            func integer(_ value: Int) throws -> JSON { .number(try LiquidJSONConversion.integerNumber(value)) }
            return try object([
                ("admittedValues", try integer(admittedValues)), ("loopIterations", try integer(loopIterations)),
                ("outputBytes", try integer(outputBytes)), ("parseNanoseconds", try parseDuration.map(nanoseconds) ?? .null),
                ("renderSteps", try integer(renderSteps)), ("schemaVersion", 1), ("sourceBytes", try integer(sourceBytes)),
                ("totalNanoseconds", try nanoseconds(totalDuration)),
            ])
        }
    }
}

extension LiquidPart {
    /// The part as a JSON object: `name`, `attributes`, `text` and, for a nested part,
    /// `parent` (the index of the enclosing part). Texts stay strings, so a host can
    /// pass `.array(try parts.map { try $0.json })` on unchanged. Source locations are
    /// not included.
    ///
    /// - Throws: A ``LiquidError`` with code ``LiquidDiagnosticCode/invalidJSON`` for an attribute that has no JSON form, or
    ///   `JSONFailure` when the object exceeds Swift-JSON's balanced limits.
    public var json: JSON {
        get throws {
            var members: [(String, JSON)] = [("attributes", try JSON(LiquidValue.object(attributes))),
                                             ("name", .string(name))]
            if let parent { members.append(("parent", .number(try LiquidJSONConversion.integerNumber(parent)))) }
            members.append(("text", .string(text)))
            return try object(members)
        }
    }
}
