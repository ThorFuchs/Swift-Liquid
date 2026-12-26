// SPDX-License-Identifier: Apache-2.0
import Foundation
import JSON
import Liquid
@testable import LiquidCLI
import Testing

@Suite("CLI contract commands", .liquidTimeLimit(.minutes(1)))
struct CLIContractTests {
    @Test func parsesCheckAndInspectContract() throws {
        let check = try CLICommandModel.parse(["check", "page.liquid", "--partials", "snippets", "--contract-config", "c.json",
                                              "--output", "report.swift", "--strict", "--format", "json"])
        #expect(check.operation == .check)
        #expect(check.strict)
        #expect(check.options["--contract-config"] == "c.json")
        let inspect = try CLICommandModel.parse(["inspect", "contract", "card.liquid", "--format", "schema"])
        #expect(inspect.operation == .inspectContract)
        #expect(inspect.format == "schema")
        #expect(throws: CLIError.self) { try CLICommandModel.parse(["check", "page.liquid", "--format", "schema"]) }
        #expect(throws: CLIError.self) { try CLICommandModel.parse(["render", "page.liquid", "--strict"]) }
        #expect(throws: CLIError.self) { try CLICommandModel.parse(["check", "page.liquid", "--strict", "--strict"]) }
        #expect(try CLICommandModel.requestedHelp(["check", "--help"])?.contains("--contract-config") == true)
        #expect(try CLICommandModel.requestedHelp(["inspect", "contract", "--help"])?.contains("schema") == true)
    }

    @Test func readsTheConfigurationRelativeToItsFile() throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: "liquid-contract-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory.appending(path: "schemas"), withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        try Data(#"{"type": "object"}"#.utf8).write(to: directory.appending(path: "schemas/post.json"))
        let config = directory.appending(path: "liquid-contract.json")
        try Data(#"{"types": {"post": "schemas/post.json"}, "globals": ["site"], "partials": "snippets", "strict": true}"#.utf8)
            .write(to: config)
        let configuration = try CLIContractConfiguration(path: config.path)
        #expect(configuration.globals == ["site"])
        #expect(configuration.strict)
        #expect(configuration.partials == directory.appending(path: "snippets").standardizedFileURL.path)
        #expect(try configuration.schemas()["post"]?.objectValue?["type"] == .string("object"))
        try Data(#"{"type": "x"}"#.utf8).write(to: config)
        #expect(throws: CLIInputError.self) { try CLIContractConfiguration(path: config.path) }
    }

    @Test func findingsUseCompilerStyleLocations() throws {
        let source = "{% doc %}\n@param {string} title\n{% enddoc %}\nÄ {{ titel }}"
        let findings = try LiquidEngine().checkContract(LiquidTemplate(source))
        let text = try LiquidCommand.findingsText(findings, path: "page.liquid", sources: [.root: ("page.liquid", source)], format: "text")
        #expect(text == """
        page.liquid:2:1: warning: Parameter 'title' is never read. [contract.unused_parameter]
        page.liquid:4:7: warning: 'titel' is read but neither declared with @param nor global. [contract.undeclared_input]

        """)
        let json = try JSON.parse(try LiquidCommand.findingsText(findings, path: "page.liquid",
                                                                 sources: [.root: ("page.liquid", source)], format: "json"))
        #expect(json.arrayValue?.first?.objectValue?["line"] == .number(try JSONNumber(parsing: "2")))
        #expect(json.arrayValue?.last?.objectValue?["rule"] == .string("contract.undeclared_input"))
    }
}
