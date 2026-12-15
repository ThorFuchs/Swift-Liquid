// SPDX-License-Identifier: Apache-2.0
import Testing
import Foundation
import JSON
@testable import Liquid
@testable import LiquidCLI

/// WP5: the CLI reads and writes JSON through Swift-JSON. Compact output must keep
/// the 3.0 bytes, which Foundation's JSONSerialization serves as the oracle for here.
@Suite struct CLIJSONTests {
    @Test func compactDiagnosticsKeepThe30Bytes() throws {
        let messages = ["a/b <>&'", "q\"\\", "\u{0}\u{1}\u{8}\u{9}\u{a}\u{b}\u{c}\u{d}\u{1b}\u{1f}\u{7f}", "é€😀\u{FEFF}", "\u{2028}\u{2029}"]
        for message in messages {
            let items: [[String: Any]] = [
                ["code": "liquid.syntax", "phase": "compilation", "severity": "error", "message": message,
                 "source": ["role": "partial", "name": message, "extent": "exact", "startUTF8": 3,
                            "endUTF8Exclusive": 9, "line": 1, "column": 4] as [String: Any]],
                ["code": "liquid.limit_exceeded", "phase": "rendering", "severity": "error", "message": "x", "resource": "renderSteps"],
            ]
            let object: [String: Any] = ["kind": "liquid.diagnostics", "schemaVersion": 1, "diagnostics": items]
            let historical = try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys, .withoutEscapingSlashes]) + Data([10])
            #expect(CLIDiagnostics.document(items) == historical)
        }
        #expect(throws: CLIJSONError.self) { try CLIJSON.value(1.5) }
    }

    @Test func dataPointerSelectsTheContextObject() throws {
        let text = #"{"site":{"a/b":{"title":"Hi"},"list":[{"n":1}],"s":"x"},"~":{"k":true}}"#
        #expect(try CLIJSON.context(text, path: "d.json", pointer: nil)["site"] != nil)
        #expect(try CLIJSON.context(text, path: "d.json", pointer: "/site/a~1b") == ["title": "Hi"])
        #expect(try CLIJSON.context(text, path: "d.json", pointer: "/site/list/0") == ["n": 1])
        #expect(try CLIJSON.context(text, path: "d.json", pointer: "/~0") == ["k": true])
        #expect(try CLIJSON.context(text, path: "d.json", pointer: "")["site"] != nil)
        let failures: [(String, String)] = [
            ("/missing", #"d.json: JSON at root: no member "missing" for --data-pointer"#),
            ("/site/list/01", #"d.json: JSON at /site/list: no element "01" for --data-pointer"#),
            ("/site/list/1", #"d.json: JSON at /site/list: no element "1" for --data-pointer"#),
            ("/site/s/x", #"d.json: JSON at /site/s: a scalar has no member "x" for --data-pointer"#),
            ("/site/s", "d.json: JSON at /site/s: --data-pointer must select an object"),
        ]
        for (pointer, message) in failures {
            do { _ = try CLIJSON.context(text, path: "d.json", pointer: pointer); Issue.record("accepted \(pointer)") }
            catch let error as CLIInputError { #expect(error.description == message) }
        }
        #expect(throws: CLIError.self) { try CLICommandModel.parse(["render", "t", "--data", "d", "--data-pointer", "site"]) }
        #expect(throws: CLIError.self) { try CLICommandModel.parse(["render", "t", "--data-pointer", "/site"]) }
        #expect(throws: CLIError.self) { try CLICommandModel.parse(["validate", "t", "--data-pointer", "/site"]) }
        #expect(try CLICommandModel.parse(["render", "t", "--data", "d", "--data-pointer", "/site"]).options["--data-pointer"] == "/site")
    }

    @Test func dataErrorsNameTheInputAndPosition() throws {
        func message(_ text: String, path: String = "ctx.json") -> String {
            do { _ = try CLIJSON.context(text, path: path, pointer: nil); return "accepted" }
            catch { return String(describing: error) }
        }
        #expect(message("{\n  \"a\": [1, 2,]}") == "ctx.json: JSON at byte 15 (line 2, column 14): Invalid JSON syntax")
        #expect(message(#"{"a":{"b":123456789012345678901}}"#, path: "-")
            == "<stdin>: JSON at /a/b: Number is outside the Liquid integer or finite Double range")
        #expect(message(#"{"a":1,"a":2}"#).hasPrefix("ctx.json: JSON at byte"))
        #expect(message("[]") == "JSON context root must be an object")
    }
}
