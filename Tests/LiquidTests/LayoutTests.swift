// SPDX-License-Identifier: Apache-2.0
import Foundation
import Liquid
import Testing

private func parse(_ source: String, profile: LiquidExtensionProfile = .layouts) throws -> LiquidTemplate {
    try LiquidTemplate(source, extensionProfile: profile)
}

private func render(_ source: String, context: LiquidObject = [:], partials: [String: String] = [:],
                    profile: LiquidExtensionProfile = .layouts) async throws -> String {
    let template = try parse(source, profile: profile)
    let parsed = try partials.mapValues { try parse($0, profile: profile) }
    return try await LiquidEngine().render(template, context: context, templates: parsed)
}

private let base = """
<title>{% block title %}Site{% endblock %}</title>|{% block %}{% endblock %}|{% block footer %}(c){% endblock %}
"""

private let card = """
[{% block header %}{{ title }}{% endblock %}|{% block %}{% endblock %}|{% block footer %}-{% endblock %}]
"""

@Suite("Layouts and slots")
struct LayoutTests {
    @Test("A page fills named blocks and the anonymous block; arguments reach only the layout")
    func layoutBlocks() async throws {
        let page = """
        {% layout 'base', section: 'blog' %}{% assign t = 'Hi' %}{% block title %}{{ t }} - {{ block.super }}{% endblock %}<h1>{{ t }}</h1>{{ section }}
        """
        let output = try await render(page, partials: ["base": base + "{{ section }}{{ t }}"])
        #expect(output == "<title>Hi - Site</title>|<h1>Hi</h1>|(c)blogHi")
    }

    /// Expected outputs recorded from LiquidJS 10.31.1 with the same layout source.
    @Test("Shared syntax renders like LiquidJS", arguments: [
        ("{% layout 'base', section: 'blog' %}{% assign t = 'Hi' %}{% block title %}{{ t }}{% endblock %}<h1>{{ t }}</h1>",
         "<title>Hi</title>|<h1>Hi</h1>|(c)blogHi"),
        ("{% layout 'base' %}{% block %}Body{% endblock %}", "<title>Site</title>|Body|(c)"),
        ("{% layout 'base' %}{% block footer %}F{% endblock %}", "<title>Site</title>||F"),
        ("{% layout 'base' %}{% block title %}{{ block.super }}!{% endblock %}", "<title>Site!</title>||(c)"),
    ])
    func liquidJSParity(page: String, expected: String) async throws {
        #expect(try await render(page, partials: ["base": base + "{{ section }}{{ t }}"]) == expected)
    }

    @Test("Layouts chain over several levels with block.super at each level")
    func layoutChain() async throws {
        let middle = """
        {% layout 'base' %}{% block title %}Docs / {{ block.super }}{% endblock %}<main>{% block %}{% endblock %}</main>
        """
        let page = "{% layout 'middle' %}{% block title %}Page / {{ block.super }}{% endblock %}Body"
        let output = try await render(page, partials: ["base": base, "middle": middle])
        #expect(output == "<title>Page / Docs / Site</title>|<main>Body</main>|(c)")
    }

    @Test("Without a layout, blocks render their own content, also through render and include")
    func blocksWithoutLayout() async throws {
        #expect(try await render("{% block a %}A{% endblock %}{% block %}B{% endblock %}") == "AB")
        #expect(try await render("{% liquid\nblock a\necho 'L'\nendblock\n%}") == "L")
        let strict = try LiquidTemplate("{% block a %}S{% endblock %}", syntaxMode: .strict, extensionProfile: .layouts)
        #expect(try await LiquidEngine().render(strict) == "S")
        #expect(try await render("{% render 'card', title: 'T' %}", partials: ["card": card]) == "[T||-]")
        #expect(try await render("{% assign title = 'I' %}{% include 'card' %}", partials: ["card": card]) == "[I||-]")
    }

    @Test("Embed fills slots; slot content sees the caller's scope, the partial only its arguments")
    func embedSlots() async throws {
        let source = """
        {% assign who = 'Ada' %}{% embed 'card', title: 'T' %}hello {{ who }}{% block footer %}by {{ who }}{{ title }}{% endblock %}{% endembed %}
        """
        let output = try await render(source, partials: ["card": card + "{{ who }}"])
        #expect(output == "[T|hello Ada|by Ada]")
        let nested = """
        {% embed 'card', title: 'outer' %}{% embed 'card', title: 'inner' %}x{% endembed %}{% endembed %}
        """
        #expect(try await render(nested, partials: ["card": card]) == "[outer|[inner|x|-]|-]")
    }

    @Test("Embedded partials can use the layout blocks of a page inside a layout")
    func embedInsideLayout() async throws {
        let page = """
        {% layout 'base' %}{% block title %}{% embed 'card', title: 'c' %}{% block footer %}{{ block.super }}!{% endblock %}{% endembed %}{% endblock %}
        """
        let output = try await render(page, partials: ["base": base, "card": card])
        #expect(output == "<title>[c||-!]</title>||(c)")
    }

    @Test("Placement and naming rules are syntax errors")
    func syntaxRules() {
        let invalid = [
            "{% layout 'a' %}{% layout 'b' %}",
            "{% if x %}{% layout 'a' %}{% endif %}",
            "{% block a %}{% endblock %}{% layout 'a' %}",
            "{% layout 'a' %}{% if x %}{% block t %}{% endblock %}{% endif %}",
            "{% block a %}{% endblock %}{% block a %}{% endblock %}",
            "{% embed 'c' %}{% block f %}{% endblock %}{% block f %}{% endblock %}{% endembed %}",
            "{% embed 'c' %}{% for i in (1..2) %}{% block f %}{% endblock %}{% endfor %}{% endembed %}",
            "{% block 'title' %}{% endblock %}",
            "{% block a, b %}{% endblock %}",
            "{% layout %}",
            "{% embed 'c', 'd' %}{% endembed %}",
        ]
        for source in invalid {
            #expect(throws: LiquidError.self, "\(source)") { _ = try parse(source) }
        }
        // Blocks may nest, and slots of different embeds may share names.
        #expect(throws: Never.self) {
            _ = try parse("{% block a %}{% block b %}{% endblock %}{% endblock %}")
            _ = try parse("{% embed 'c' %}{% block f %}{% endblock %}{% endembed %}{% embed 'c' %}{% block f %}{% endblock %}{% endembed %}")
        }
    }

    @Test("The profile is opt-in and combines with application profiles")
    func profile() throws {
        #expect(throws: LiquidError.self) { _ = try LiquidTemplate("{% layout 'a' %}") }
        #expect(LiquidExtensionProfile.layouts.name == "layouts")
        #expect(LiquidExtensionProfile.layouts.tagNames == ["block", "embed", "layout"])
        let app = try LiquidExtensionProfile(name: "com.example.app", tags: [LiquidTag.inline("year") { _ in "2026" }])
        let combined = try LiquidExtensionProfile.combining([.layouts, app])
        #expect(combined.name == "com.example.app+layouts")
        let clash = try LiquidExtensionProfile(name: "com.example.block",
                                               tags: [LiquidTag.block("block") { try await $0.renderBody() }])
        #expect(throws: LiquidError.self) { _ = try LiquidExtensionProfile.combining([.layouts, clash]) }
        #expect(throws: LiquidError.self) { _ = try LiquidExtensionProfile(name: "layouts") }
    }

    @Test("Application tags and layouts render together on the asynchronous path")
    func combinedRendering() async throws {
        let shout = LiquidTag.block("shout") { try await $0.renderBody().uppercased() }
        let profile = try LiquidExtensionProfile.combining([.layouts,
            try LiquidExtensionProfile(name: "com.example.shout", tags: [shout])])
        let output = try await render("{% layout 'base' %}{% block title %}{% shout %}x{% endshout %}{% endblock %}",
                                      partials: ["base": base], profile: profile)
        #expect(output == "<title>X</title>||(c)")
    }

    @Test("Inspection reports the layout, block names and partial references")
    func inspection() throws {
        let page = try parse("{% layout 'base' %}{% block title %}{% endblock %}{% embed 'card' %}{% block footer %}{% endblock %}{% endembed %}{% block %}{% endblock %}")
        let inspection = try LiquidEngine().inspect(page)
        #expect(inspection.layoutName == "base")
        #expect(inspection.blockNames == ["footer", "title"])
        #expect(inspection.literalPartialNames == ["base", "card"])
        #expect(inspection.customTagNames.isEmpty)
        #expect(inspection.variableRoots.isEmpty)
        let dynamic = try LiquidEngine().inspect(parse("{% layout page.layout %}"))
        #expect(dynamic.layoutName == nil)
        #expect(dynamic.hasDynamicPartials)
        #expect(dynamic.variableRoots == ["page"])
    }

    @Test("Report rendering matches plain rendering")
    func reportRendering() async throws {
        let page = try parse("{% layout 'base' %}{% block title %}{{ who }}{% endblock %}x")
        let parsed = ["base": try parse(base)]
        let options = LiquidReportOptions(composition: .parsed(parsed), recordOrigins: LiquidOriginRecording())
        let report = try await LiquidEngine().renderReport(page, context: ["who": "Ada"], options: options)
        #expect(report.output == "<title>Ada</title>|x|(c)")
        #expect(report.output == (try await LiquidEngine().render(page, context: ["who": "Ada"], templates: parsed)))
    }

    @Test("A layout cycle hits the rendering limits")
    func layoutCycle() async throws {
        await #expect(throws: (any Error).self) {
            _ = try await render("{% layout 'a' %}", partials: ["a": "{% layout 'b' %}", "b": "{% layout 'a' %}"])
        }
    }

    @Test("Layout rendering honors cancellation")
    func cancellationDuringLayouts() async throws {
        let task = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return try await render("{% layout 'base' %}{% block title %}t{% endblock %}", partials: ["base": base])
        }
        await #expect(throws: CancellationError.self) { _ = try await task.value }
    }
}
