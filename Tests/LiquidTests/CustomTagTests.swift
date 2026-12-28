// SPDX-License-Identifier: Apache-2.0
import Foundation
@_spi(LiquidTools) import Liquid
import Testing

private func profile(_ tags: [LiquidTagDefinition], replacing: Set<String> = []) throws -> LiquidExtensionProfile {
    try LiquidExtensionProfile(name: "test.tags", tags: tags, replacingStandardTags: replacing)
}

private let year = LiquidTag.inline("year") { _ in "2024" }

private let greet = LiquidTag.inline("greet", markup: .arguments) { call in
    try call.arguments.rejectUnknownNamed(["punct"])
    return "Hello, \(try call.arguments.string(0))\(try call.arguments.string(named: "punct", default: "."))"
}

private let shout = LiquidTag.block("shout") { call in
    try await call.renderBody().uppercased()
}

private let repeatTag = LiquidTag.block("repeat", markup: .arguments) { call in
    var output = ""
    for _ in 0..<(try call.arguments.int(0)) { output += try await call.renderBody() }
    return output
}

private let verbatim = LiquidTag.block("verbatim", body: .raw) { call in
    "[" + (call.rawBody ?? "nil") + "]"
}

private let note = LiquidTag.inline("note", markup: .raw) { call in "<\(call.markup)>" }

/// Jekyll-style include: parameters under `include`, shared scope.
private let jekyllInclude = LiquidTag.inline("include", markup: .partialReference) { call in
    guard let name = call.partialName else { throw LiquidTagFailure("missing partial") }
    return try await call.renderPartial(name, assigning: ["include": .object(call.arguments.named)], scope: .shared)
}

private let embed = LiquidTag.inline("embed", markup: .partialReference) { call in
    try await call.renderPartial(call.partialName ?? "", assigning: ["params": .object(call.arguments.named)])
}

private let failing = LiquidTag.inline("failing") { _ in throw LiquidTagFailure("no luck") }

private let all: [LiquidTagDefinition] = [year, greet, shout, repeatTag, verbatim, note, failing]

private func render(_ source: String, _ tags: [LiquidTagDefinition] = all, replacing: Set<String> = [],
                    context: LiquidObject = [:], partials: [String: String] = [:]) async throws -> String {
    let profile = try profile(tags, replacing: replacing)
    let template = try LiquidTemplate(source, extensionProfile: profile)
    let parsed = try partials.mapValues { try LiquidTemplate($0, extensionProfile: profile) }
    return try await LiquidEngine().render(template, context: context, templates: parsed)
}

@Suite("Custom tags")
struct CustomTagTests {
    @Test("Inline tags with no markup and with arguments")
    func inlineTags() async throws {
        #expect(try await render("{% year %}") == "2024")
        #expect(try await render("{% greet who, punct: '!' %}", context: ["who": "Ada"]) == "Hello, Ada!")
        #expect(try await render("{% greet 'Bo' %}") == "Hello, Bo.")
        #expect(try await render("{% note  any <text> here  %}") == "<any <text> here>")
        #expect(try await render("{% liquid\nyear\necho '-'\ngreet 'Cy'\n%}") == "2024-Hello, Cy.")
    }

    @Test("Liquid bodies render in the current scope, as often as asked")
    func liquidBodies() async throws {
        #expect(try await render("{% shout %}hi {{ who }}{% endshout %}!", context: ["who": "ada"]) == "HI ADA!")
        #expect(try await render("{% repeat 3 %}{% if true %}x{% endif %}{% endrepeat %}") == "xxx")
        #expect(try await render("{% repeat 2 %}{% shout %}a{% endshout %}b{% endrepeat %}") == "AbAb")
        #expect(try await render("{% liquid\nshout\necho 'q'\nendshout\n%}") == "Q")
    }

    @Test("Raw bodies are not parsed")
    func rawBodies() async throws {
        #expect(try await render("{% verbatim %}{{ x | nope: }}{% if %}{% endverbatim %}") == "[{{ x | nope: }}{% if %}]")
        #expect(try await render("{% verbatim -%}\n  a\n{%- endverbatim %}") == "[a]")
        #expect(try await render("{% verbatim %}{% endverbatim %}") == "[]")
    }

    @Test("Partials render with shared or isolated scope")
    func partials() async throws {
        let partials = ["note.html": "{{ include.title }}{% assign leaked = 'from include' %}",
                        "card.html": "{{ params.x }}/{{ outer }}/{{ local }}{% assign leaked = 'card' %}"]
        let tags = all + [jekyllInclude, embed]
        #expect(try await render("{% include note.html title=\"Hi there\" %}|{{ leaked }}", tags, replacing: ["include"],
                                 partials: partials) == "Hi there|from include")
        #expect(try await render("{% include {{ page.file }} title=page.title %}", tags, replacing: ["include"],
                                 context: ["page": .object(["file": "note.html", "title": "T"])], partials: partials) == "T")
        #expect(try await render("{% include {{ f }}.html title='M' %}", tags, replacing: ["include"],
                                 context: ["f": "note"], partials: partials) == "M")
        let embedded = try await render("{% assign local = 'l' %}{% embed card.html x=1 %}|{{ leaked }}", all + [embed], context: ["outer": "o"],
                                 partials: partials)
        // Like `render`: input variables are visible, template locals are not, nothing leaks.
        #expect(embedded == "1/o/|")
    }

    @Test("Inspection reports tags, markup variables and partial references")
    func inspection() throws {
        let profile = try profile(all + [embed])
        let inspection = try LiquidEngine().inspect(
            try LiquidTemplate("{% greet who, punct: mark %}{% shout %}{{ body }}{% endshout %}{% note x %}"
                + "{% embed card.html a=b %}{% embed {{ dyn }} %}", extensionProfile: profile))
        #expect(inspection.customTagNames == ["embed", "greet", "note", "shout"])
        #expect(inspection.hasOpaqueTags)
        #expect(inspection.variableRoots == ["b", "body", "dyn", "mark", "who"])
        #expect(inspection.literalPartialNames == ["card.html"])
        #expect(inspection.hasDynamicPartials)
    }

    @Test("Syntax errors in custom tags")
    func syntaxErrors() async throws {
        let profile = try profile(all)
        for (source, message) in [
            ("{% year 1 %}", "Tag 'year' takes no markup"),
            ("{% shout %}a", "'shout' tag was never closed"),
            ("{% verbatim %}a", "'verbatim' tag was never closed"),
            ("a{% endshout %}", "Unexpected closing directive 'endshout'"),
            ("{% shout %}{% else %}{% endshout %}", "Unexpected branch directive"),
            ("{% greet a b %}", "Invalid markup for tag 'greet'"),
        ] {
            #expect {
                _ = try LiquidTemplate(source, extensionProfile: profile)
            } throws: { error in
                "\(error)".contains(message)
            }
        }
        // Without the profile, the names stay unknown tags.
        #expect(throws: LiquidError.self) { _ = try LiquidTemplate("{% year %}", syntaxMode: .strict) }
    }

    @Test("Tag failures recover like filter failures")
    func failures() async throws {
        let template = try LiquidTemplate("a{% failing %}b", extensionProfile: try profile(all))
        let result = try await LiquidEngine().renderWithDiagnostics(template)
        #expect(result.diagnostics.map(\.message) == ["Liquid error: Tag 'failing' failed: no luck"]
                || result.diagnostics.first?.message.contains("no luck") == true)
        await #expect(throws: LiquidError.self) { _ = try await LiquidEngine().render(template) }
    }

    @Test("Tag definitions are validated")
    func validation() throws {
        let body: nonisolated(nonsending) @Sendable (LiquidTagCall) async throws -> String = { _ in "" }
        for name in ["if", "Bad", "endthing", "", "include"] {
            #expect(throws: LiquidError.self) { _ = try profile([LiquidTag.inline(name, render: body)]) }
        }
        #expect(throws: LiquidError.self) { _ = try profile([year, year]) }
        #expect(throws: LiquidError.self) { _ = try profile([year], replacing: ["render"]) }
        #expect(throws: LiquidError.self) { _ = try profile([year], replacing: ["include"]) }
        #expect(throws: LiquidError.self) {
            _ = try profile([LiquidTag.block("include", render: body)], replacing: ["include"])
        }
        let other = try LiquidExtensionProfile(name: "other", tags: [year])
        #expect(throws: LiquidError.self) { _ = try LiquidExtensionProfile.combining([try profile([year]), other]) }
        let replaced = try profile([jekyllInclude], replacing: ["include"])
        #expect(replaced.tagNames == ["include"])
        #expect(replaced.replacedStandardTags == ["include"])
    }

    @Test("The call exposes the template name and is unusable afterwards")
    func callContext() async throws {
        final class Kept: @unchecked Sendable { var calls: [LiquidTagCallBox] = [] }
        let kept = Kept()
        let where_ = LiquidTag.inline("where_am_i") { call in
            kept.calls.append(LiquidTagCallBox(call))
            return call.context.templateName ?? "<root>"
        }
        let output = try await render("{% where_am_i %}|{% render 'inner' %}", [where_],
                                      partials: ["inner": "{% where_am_i %}"])
        #expect(output == "<root>|inner")
        let call = try #require(kept.calls.first).call
        await #expect(throws: LiquidError.self) { _ = try await call.renderBody() }
        await #expect(throws: LiquidError.self) { _ = try await call.renderPartial("inner") }
    }
}

private struct LiquidTagCallBox: @unchecked Sendable {
    let call: LiquidTagCall
    init(_ call: LiquidTagCall) { self.call = call }
}
