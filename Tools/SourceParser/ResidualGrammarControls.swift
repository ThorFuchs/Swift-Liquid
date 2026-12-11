// SPDX-License-Identifier: Apache-2.0
// W1.2 finite source-linked residual observations. No production route or fallback.
import Foundation

private struct ResidualInput: Decodable {
    let currentReview: Review
    struct Review: Decodable {
        let w12bBatch: Batch
        let w12ClosureProbeBatch: Batch?
    }
    struct Batch: Decodable {
        let schema: String
        let cases: [Probe]
    }
    struct Probe: Decodable {
        let id: String
        let source: String
        let sites: [String]
        let tags: [String]
        let kind: String
        let expected: String?
    }
}

private struct ResidualFailure: Error, CustomStringConvertible {
    let description: String
}

private func observe(_ source: String, mode: LiquidSyntaxMode, profile: LiquidExtensionProfile,
                     native: Bool, context: LiquidObject, partial: LiquidTemplate,
                     publicProduct: Bool = false) async throws -> [String: Any] {
    var row: [String: Any] = ["phase": "compile"]
    do {
        let template: LiquidTemplate
        if native {
            let invocation = try SONativeInvocation(text: source, name: "w12-residual", limits: .default)
            let result = try invocation.finish(mode: mode, extensionProfile: profile)
            template = result.template
            row["work"] = result.work
            row["recoveries"] = result.recoveries.map { witness -> [String: Any] in
                ["reason": witness.diagnostic, "lower": witness.span.range.lowerBound, "upper": witness.span.range.upperBound]
            }
        } else if publicProduct {
            template = try LiquidTemplate(source, syntaxMode: mode, extensionProfile: profile)
        } else {
            template = try historicalTemplate(source, syntaxMode: mode, extensionProfile: profile)
        }
        guard template.source.utf8.elementsEqual(source.utf8),
              template.syntaxMode == mode, template.extensionProfile == profile else {
            throw ResidualFailure(description: "Source/mode/profile custody differs")
        }
        let engine = LiquidEngine(strictFilters: true)
        row["phase"] = "inspect"
        let inspection = try engine.inspect(template)
        row["inspection"] = [
            "variableRoots": inspection.variableRoots, "filterNames": inspection.filterNames,
            "literalPartialNames": inspection.literalPartialNames,
            "hasDynamicPartials": inspection.hasDynamicPartials
        ] as [String: Any]
        row["phase"] = "render"
        let rendered = try await engine.renderWithDiagnostics(template, context: context, templates: ["p": partial])
        row["outcome"] = rendered.diagnostics.isEmpty ? "rendered" : "renderedWithDiagnostics"
        row["output"] = rendered.output
        row["diagnostics"] = rendered.diagnostics.map { diagnostic -> [String: Any] in
            ["message": diagnostic.message,
             "line": diagnostic.line.map { $0 as Any } ?? NSNull(),
             "templateName": diagnostic.templateName.map { $0 as Any } ?? NSNull()]
        }
    } catch LiquidError.syntax(let message, let line, let column) {
        row["outcome"] = "syntax"
        row["reason"] = message
        row["line"] = line.map { $0 as Any } ?? NSNull()
        row["column"] = column.map { $0 as Any } ?? NSNull()
    } catch SPFailure.unsupported(let reason, let offset) {
        row["outcome"] = "experimentalUnsupported"
        row["reason"] = reason
        row["offset"] = offset
    } catch SPFailure.syntax(let reason, let offset) {
        row["outcome"] = "experimentalSyntax"
        row["reason"] = reason
        row["offset"] = offset
    } catch SPFailure.invalidOwnership {
        row["outcome"] = "invalidOwnership"
    } catch LiquidError.limitExceeded(let name) {
        row["outcome"] = "resourceLimit"
        row["reason"] = name
    } catch LiquidError.invalidValue(let message) {
        row["outcome"] = "invalidValue"
        row["reason"] = message
    } catch LiquidError.rendering(let message) {
        row["outcome"] = "renderError"
        row["reason"] = message
    }
    // Cancellation and unrecognized failures propagate, never count as syntax.
    return row
}

@main struct ResidualGrammarControls {
    static func main() async throws {
        let arguments = CommandLine.arguments
        let closure = arguments.count == 3 && arguments[2] == "--closure"
        guard arguments.count == 2 || closure else {
            throw ResidualFailure(description: "Expected exact residual register path and optional --closure")
        }
        let data = try Data(contentsOf: URL(fileURLWithPath: arguments[1]))
        let review = try JSONDecoder().decode(ResidualInput.self, from: data).currentReview
        let batch: ResidualInput.Batch
        if closure {
            guard let separate = review.w12ClosureProbeBatch else {
                throw ResidualFailure(description: "Missing separate closure boundary population")
            }
            batch = separate
        } else {
            batch = review.w12bBatch
        }
        guard batch.schema == (closure ? "W1.2-closure-boundary-probes-v1" : "W1.2-bounded-residual-matrix-v1"),
              batch.cases.count == (closure ? 39 : 94),
              Set(batch.cases.map(\.id)).count == batch.cases.count,
              batch.cases.allSatisfy({ $0.source.utf8.count <= 1024 }) else {
            throw ResidualFailure(description: "Residual input inventory changed")
        }
        let context: LiquidObject = [
            "value": "V", "unused": "U", "other": "O", "x": "X",
            "items": ["a", "b"], "-": "D", "123abc": "digits", "hidden": ["v": "H"]
        ]
        var rows: [[String: Any]] = []
        for (mode, modeName) in [(LiquidSyntaxMode.lax, "lax"), (.strict, "strict"), (.strict2, "strict2")] {
            for (profile, profileName) in [(LiquidExtensionProfile.standard, "standard"), (.closedSystemV1, "closedSystemV1")] {
                let oldPartial = try historicalTemplate("P", syntaxMode: mode, extensionProfile: profile)
                let publicPartial = try LiquidTemplate("P", syntaxMode: mode, extensionProfile: profile)
                let partialInvocation = try SONativeInvocation(text: "P", name: "w12-partial", limits: .default)
                let newPartial = try partialInvocation.finish(mode: mode, extensionProfile: profile).template
                for item in batch.cases {
                    let before = try await observe(item.source, mode: mode, profile: profile, native: false,
                                                   context: context, partial: oldPartial)
                    let after = try await observe(item.source, mode: mode, profile: profile, native: true,
                                                  context: context, partial: newPartial)
                    let product = try await observe(item.source, mode: mode, profile: profile, native: false,
                        context: context, partial: publicPartial, publicProduct: true)
                    var row: [String: Any] = [
                        "id": item.id, "source": item.source, "sourceBytes": Array(item.source.utf8),
                        "sites": item.sites, "tags": item.tags, "kind": item.kind,
                        "mode": modeName, "profile": profileName, "legacy": before, "native": after, "publicProduct": product
                    ]
                    if let expected = item.expected { row["expected"] = expected }
                    rows.append(row)
                }
            }
        }
        let report: [String: Any] = [
            "status": "OBSERVATIONS_ONLY_DISPOSITION_REQUIRED",
            "scope": closure ? "W1.2 closure boundary characterization" : "W1.2 finite residual matrix",
            "sourceCases": batch.cases.count,
            "observations": rows.count, "rows": rows
        ]
        let output = try JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys])
        FileHandle.standardOutput.write(output)
        FileHandle.standardOutput.write(Data([10]))
    }
}
