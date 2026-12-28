// SPDX-License-Identifier: Apache-2.0
import Liquid
import Testing

@Suite("Contract findings as report issues")
struct ContractDiagnosticCodeTests {
    private let rules: [(LiquidContractFinding.Rule, LiquidDiagnosticCode)] = [
        (.malformedParameter, .contractMalformedParameter), (.duplicateParameter, .contractDuplicateParameter),
        (.invalidType, .contractInvalidType), (.invalidDefault, .contractInvalidDefault),
        (.duplicateDoc, .contractDuplicateDoc), (.unusedParameter, .contractUnusedParameter),
        (.missingArgument, .contractMissingArgument), (.unrecognizedArgument, .contractUnrecognizedArgument),
        (.argumentType, .contractArgumentType), (.duplicateArgument, .contractDuplicateArgument),
        (.undeclaredInput, .contractUndeclaredInput), (.unknownField, .contractUnknownField),
        (.typeMisuse, .contractTypeMisuse),
        (.unknownSlot, .contractUnknownSlot), (.undeclaredPart, .contractUndeclaredPart),
        (.unusedPart, .contractUnusedPart),
    ]

    @Test func everyRuleHasItsOwnCode() {
        for (rule, code) in rules {
            #expect(rule.diagnosticCode == code)
            #expect(code.rawValue == "liquid." + rule.rawValue)
        }
        #expect(Set(rules.map(\.1.rawValue)).count == rules.count)
        #expect(LiquidContractFinding.Rule(rawValue: "contract.host_specific").diagnosticCode == nil)
    }

    @Test func findingBecomesAnInspectionIssueWithItsExactRange() throws {
        let source = "{% doc %}\n  @param {string} title\n{% enddoc %}{{ titel }}"
        let template = try LiquidTemplate(source)
        let findings = try LiquidEngine().checkContract(template, in: .init())
        let undeclared = try #require(findings.first { $0.rule == .undeclaredInput })
        let issue = try #require(undeclared.issue)
        #expect(issue.code == .contractUndeclaredInput && issue.phase == .inspection)
        #expect(issue.message == undeclared.message && issue.resource == nil)
        let range = try #require(undeclared.range)
        let location = try #require(issue.source)
        #expect(location.sourceID == range.template && location.line == nil && location.column == nil)
        #expect(location.extent == .exact(startUTF8: range.utf8.lowerBound, endUTF8: range.utf8.upperBound))
        #expect(String(decoding: Array(source.utf8)[range.utf8], as: UTF8.self).contains("titel"))
    }

    @Test func findingWithoutRangeOrCodeKeepsNothingInvented() {
        let unlocated = LiquidContractFinding(rule: .duplicateDoc, severity: .warning, message: "second doc", range: nil)
        #expect(unlocated.issue?.source == nil)
        #expect(unlocated.issue?.code == .contractDuplicateDoc)
        let foreign = LiquidContractFinding(rule: .init(rawValue: "contract.host_specific"), severity: .error,
                                            message: "host rule", range: nil)
        #expect(foreign.issue == nil)
    }
}
