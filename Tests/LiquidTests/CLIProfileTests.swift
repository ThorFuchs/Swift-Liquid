// SPDX-License-Identifier: Apache-2.0
import Foundation
import JSON
import Liquid
@testable import LiquidCLI
import Testing

@Suite("CLI profile selection", .liquidTimeLimit(.minutes(1)))
struct CLIProfileTests {
    private func directory() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appending(path: "liquid-profile-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: url.appending(path: "partials"), withIntermediateDirectories: true)
        return url
    }

    private func write(_ text: String, _ url: URL) throws { try Data(text.utf8).write(to: url) }

    @Test func parsesProfilesAndParts() throws {
        let render = try CLICommandModel.parse(["render", "page.liquid", "--profile", "layouts,parts"])
        #expect(render.profileNames == ["layouts", "parts"])
        #expect(try render.extensionProfile().tagNames == ["block", "embed", "layout", "part"])
        let parts = try CLICommandModel.parse(["render", "mail.liquid", "--parts"])
        #expect(parts.parts && parts.profileNames == ["parts"])
        let both = try CLICommandModel.parse(["render", "mail.liquid", "--profile", "parts", "--parts"])
        #expect(both.profileNames == ["parts"])
        #expect(try CLICommandModel.parse(["validate", "page.liquid"]).extensionProfile() == .standard)
        for command in [["validate"], ["check"], ["inspect", "template"], ["inspect", "contract"]] {
            #expect(try CLICommandModel.parse(command + ["p.liquid", "--profile", "layouts"]).profileNames == ["layouts"])
        }
        #expect(throws: CLIError.self) { try CLICommandModel.parse(["render", "p.liquid", "--profile", "jekyll"]) }
        #expect(throws: CLIError.self) { try CLICommandModel.parse(["render", "p.liquid", "--profile", "parts,parts"]) }
        #expect(throws: CLIError.self) { try CLICommandModel.parse(["render", "p.liquid", "--profile", "layouts,"]) }
        #expect(throws: CLIError.self) { try CLICommandModel.parse(["inspect", "dependencies", "p.liquid", "--profile", "layouts"]) }
        #expect(throws: CLIError.self) { try CLICommandModel.parse(["validate", "p.liquid", "--parts"]) }
        #expect(throws: CLIError.self) { try CLICommandModel.parse(["render", "p.liquid", "--parts", "--parts"]) }
        #expect(try CLICommandModel.requestedHelp(["render", "--help"])?.contains("--parts") == true)
    }

    @Test func rendersLayoutsAndPrintsParts() async throws {
        let dir = try directory()
        defer { try? FileManager.default.removeItem(at: dir) }
        try write("<main>{% block %}{% endblock %}</main>", dir.appending(path: "partials/base.liquid"))
        try write("""
        {% layout 'base' %}{% part 'subject', lang: 'en' %}Hi {{ name }}{% endpart %}|{% part 'body' %}Text{% endpart %}
        """, dir.appending(path: "mail.liquid"))
        try write(#"{"name": "Ada"}"#, dir.appending(path: "data.json"))
        let out = dir.appending(path: "out.txt")
        var stage = CLIStage.arguments
        try await LiquidCommand.run(["render", dir.appending(path: "mail.liquid").path, "--profile", "layouts,parts",
                                     "--partials", dir.appending(path: "partials").path,
                                     "--data", dir.appending(path: "data.json").path, "--output", out.path], stage: &stage)
        #expect(try String(contentsOf: out, encoding: .utf8) == "<main>Hi Ada|Text</main>")

        try await LiquidCommand.run(["render", dir.appending(path: "mail.liquid").path, "--profile", "layouts", "--parts",
                                     "--partials", dir.appending(path: "partials").path,
                                     "--data", dir.appending(path: "data.json").path, "--output", out.path], stage: &stage)
        let parts = try JSON.parse(try String(contentsOf: out, encoding: .utf8))
        #expect(parts == (try JSON.parse("""
        [{"attributes": {"lang": "en"}, "name": "subject", "text": "Hi Ada"},
         {"attributes": {}, "name": "body", "text": "Text"}]
        """)))

        // Without the profile, layout tags are unknown.
        await #expect(throws: (any Error).self) {
            try await LiquidCommand.run(["validate", dir.appending(path: "mail.liquid").path], stage: &stage)
        }
        try await LiquidCommand.run(["validate", dir.appending(path: "mail.liquid").path, "--profile", "layouts,parts"],
                                    stage: &stage)
    }
}
