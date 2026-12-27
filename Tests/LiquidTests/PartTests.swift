// SPDX-License-Identifier: Apache-2.0
import Foundation
import JSON
import Liquid
import Testing

private let profile = try! LiquidExtensionProfile.combining([.parts, .layouts])

private func parse(_ source: String, profile: LiquidExtensionProfile = profile) throws -> LiquidTemplate {
    try LiquidTemplate(source, extensionProfile: profile)
}

private func report(_ source: String, context: LiquidObject = [:], partials: [String: String] = [:],
                    recording: LiquidPartRecording? = .init()) async throws -> LiquidRenderReport {
    let template = try parse(source)
    let parsed = try partials.mapValues { try parse($0) }
    let options = recording.map {
        LiquidReportOptions(composition: .parsed(parsed), recordParts: $0)
    } ?? LiquidReportOptions(composition: .parsed(parsed))
    return try await LiquidEngine().renderReport(template, context: context, options: options)
}

/// Name, attributes as text and the part text, for compact expectations.
private func summary(_ parts: [LiquidPart]?) -> [String] {
    (parts ?? []).map { part in
        let attributes = part.attributes.entries.map { "\($0.key)=\($0.value.stringValue ?? "?")" }.joined(separator: ",")
        let parent = part.parent.map { "^\($0)" } ?? ""
        return "\(part.name)\(attributes.isEmpty ? "" : "[\(attributes)]")\(parent):\(part.text)"
    }
}

private let chat: LiquidObject = ["history": .array([
    .object(["role": "user", "text": "Hi"]), .object(["role": "assistant", "text": "Hello"]),
])]

@Suite("Structured rendering with parts")
struct PartTests {
    @Test("Parts repeat in loops, carry attributes and leave the output unchanged")
    func loopsAndAttributes() async throws {
        let source = """
        {% part 'system' %}Be brief.{% endpart %}{% for m in history %}{% part 'message', role: m.role %}{{ m.text }}{% endpart %}{% endfor %}
        """
        let recorded = try await report(source, context: chat)
        #expect(recorded.output == "Be brief.HiHello")
        #expect(summary(recorded.parts) == ["system:Be brief.", "message[role=user]:Hi", "message[role=assistant]:Hello"])
        let plain = try await report(source, context: chat, recording: nil)
        #expect(plain.output == recorded.output)
        #expect(plain.parts == nil)
        let rendered = try await LiquidEngine().render(try parse(source), context: chat)
        #expect(rendered == recorded.output)
    }

    @Test("Parts in partials are listed in output order with their include stack")
    func partials() async throws {
        let recorded = try await report("{% part 'a' %}A{% endpart %}{% render 'p' %}{% part 'c' %}C{% endpart %}",
                                        partials: ["p": "{% part 'b' %}B{% endpart %}"])
        #expect(recorded.output == "ABC")
        #expect(summary(recorded.parts) == ["a:A", "b:B", "c:C"])
        let parts = try #require(recorded.parts)
        #expect(parts[0].includeStack.isEmpty)
        #expect(parts[1].includeStack.count == 1)
        #expect(parts[1].source?.template == .partial("p"))
        #expect(parts[0].source?.template == .root)
    }

    @Test("Parts keep output order through layouts, the default slot and embeds")
    func layoutOrder() async throws {
        let base = "{% part 'subject' %}{% block subject %}{% endblock %}{% endpart %}|{% block %}{% endblock %}"
        let page = "{% layout 'base' %}{% part 'body' %}Body{% endpart %}{% block subject %}Hi{% endblock %}"
        let recorded = try await report(page, partials: ["base": base])
        #expect(recorded.output == "Hi|Body")
        #expect(summary(recorded.parts) == ["subject:Hi", "body:Body"])

        let card = "{% part 'head' %}{% block header %}H{% endblock %}{% endpart %}[{% block %}{% endblock %}]"
        let caller = "{% part 'outer' %}{% embed 'card' %}{% part 'slot' %}S{% endpart %}{% endembed %}{% endpart %}"
        let embedded = try await report(caller, partials: ["card": card])
        #expect(embedded.output == "H[S]")
        #expect(summary(embedded.parts) == ["outer:H[S]", "head^0:H", "slot^0:S"])
    }

    @Test("A layout without an anonymous block drops the default slot and its parts")
    func droppedSlot() async throws {
        let recorded = try await report("{% layout 'base' %}{% part 'gone' %}G{% endpart %}",
                                        partials: ["base": "{% part 'kept' %}K{% endpart %}"])
        #expect(recorded.output == "K")
        #expect(summary(recorded.parts) == ["kept:K"])
    }

    @Test("Nested parts are listed in start order with their parent")
    func nesting() async throws {
        let recorded = try await report("{% part 'outer' %}<{% part 'inner', n: 1 %}i{% endpart %}>{% endpart %}")
        #expect(recorded.output == "<i>")
        #expect(summary(recorded.parts) == ["outer:<i>", "inner[n=?]^0:i"])
        #expect(recorded.parts?[1].attributes["n"] == .integer(1))
    }

    @Test("A part with only whitespace keeps its text", arguments: [true, false])
    func blankBody(recording: Bool) async throws {
        let recorded = try await report("{% if true %}{% part 'ws' %}  {% endpart %}{% endif %}",
                                        recording: recording ? .init() : nil)
        #expect(recorded.output == "  ")
        if recording { #expect(summary(recorded.parts) == ["ws:  "]) }
    }

    @Test("Parts directly inside capture or ifchanged are syntax errors", arguments: [
        "{% capture c %}{% part 'x' %}X{% endpart %}{% endcapture %}",
        "{% for i in (1..2) %}{% ifchanged %}{% part 'x' %}X{% endpart %}{% endifchanged %}{% endfor %}",
        "{% part %}X{% endpart %}",
        "{% part 'a', 'b' %}X{% endpart %}",
    ])
    func syntaxErrors(source: String) {
        #expect(throws: LiquidError.self) { try parse(source) }
    }

    @Test("Parts reached through capture, ifchanged or block.super fail at render time", arguments: [
        ("{% capture c %}{% render 'p' %}{% endcapture %}", false),
        ("{% ifchanged %}{% render 'p' %}{% endifchanged %}", false),
        ("{% layout 'base' %}{% block x %}N{{ block.super }}{% endblock %}", true),
    ])
    func renderErrors(source: String, viaLayout: Bool) async throws {
        let partials = viaLayout
            ? ["base": "{% block x %}{% part 'old' %}O{% endpart %}{% endblock %}"]
            : ["p": "{% part 'x' %}X{% endpart %}"]
        for recording in [LiquidPartRecording?.some(.init()), nil] {
            await #expect(throws: LiquidOperationFailure.self) {
                _ = try await report(source, partials: partials, recording: recording)
            }
        }
    }

    @Test("A replacement that does not use block.super may replace a block holding parts")
    func replacedWithoutSuper() async throws {
        let recorded = try await report("{% layout 'base' %}{% block x %}{% part 'new' %}N{% endpart %}{% endblock %}",
                                        partials: ["base": "{% block x %}{% part 'old' %}O{% endpart %}{% endblock %}"])
        #expect(recorded.output == "N")
        #expect(summary(recorded.parts) == ["new:N"])
    }

    @Test("Parts inside application tag bodies are refused")
    func applicationTags() async throws {
        let wrap = LiquidTag.block("wrap") { call in "(" + (try await call.renderBody()) + ")" }
        let combined = try LiquidExtensionProfile.combining([.parts, try LiquidExtensionProfile(name: "app", tags: [wrap])])
        #expect(throws: LiquidError.self) {
            try LiquidTemplate("{% wrap %}{% part 'x' %}X{% endpart %}{% endwrap %}", extensionProfile: combined)
        }
        let ok = try LiquidTemplate("{% part 'x' %}{% wrap %}X{% endwrap %}{% endpart %}", extensionProfile: combined)
        let recorded = try await LiquidEngine().renderReport(ok, options: .init(recordParts: .init()))
        #expect(summary(recorded.parts) == ["x:(X)"])
    }

    @Test("Part names are expressions; non-strings fail and the limit is enforced")
    func namesAndLimits() async throws {
        let recorded = try await report("{% for m in history %}{% part m.role %}.{% endpart %}{% endfor %}", context: chat)
        #expect(summary(recorded.parts) == ["user:.", "assistant:."])
        await #expect(throws: LiquidOperationFailure.self) {
            _ = try await report("{% part 1 %}x{% endpart %}")
        }
        await #expect(throws: LiquidOperationFailure.self) {
            _ = try await report("{% for i in (1..3) %}{% part 'p' %}x{% endpart %}{% endfor %}",
                                 recording: .init(maxParts: 2))
        }
    }

    @Test("Without the profile the tag is unknown; the profile name is reserved")
    func profile() throws {
        #expect(throws: LiquidError.self) { try LiquidTemplate("{% part 'x' %}X{% endpart %}") }
        #expect(throws: LiquidError.self) { try LiquidExtensionProfile(name: "parts") }
        #expect(LiquidExtensionProfile.parts.description == "parts")
    }

    @Test("Parts work with origins, read sets and a sink in the same report")
    func otherObservers() async throws {
        let template = try parse("{% part 'm', role: who %}{{ text }}{% endpart %}")
        let sink = LiquidStringSink()
        let recorded = try await LiquidEngine().renderReport(template, context: ["who": "user", "text": "Hi"],
            options: .init(recordOrigins: .init(), recordReads: .init(), recordParts: .init()), into: sink)
        #expect(await sink.output == "Hi")
        #expect(summary(recorded.parts) == ["m[role=user]:Hi"])
        #expect(recorded.origins != nil)
        #expect(recorded.reads?.values.count == 2)
    }

    @Test("Inspection lists literal part names")
    func inspection() throws {
        let literal = try LiquidEngine().inspect(parse("{% part 'b' %}{% part 'a' %}{% endpart %}{% endpart %}"))
        #expect(literal.partNames == ["a", "b"])
        #expect(!literal.hasDynamicPartNames)
        let dynamic = try LiquidEngine().inspect(parse("{% part name %}{% endpart %}"))
        #expect(dynamic.partNames.isEmpty)
        #expect(dynamic.hasDynamicPartNames)
        #expect(dynamic.variableRoots == ["name"])
        #expect(dynamic.customTagNames.isEmpty)
    }
}

@Suite("Parts as JSON")
struct PartJSONTests {
    @Test("A part projects to an object with its attributes, text and parent")
    func projection() async throws {
        let template = try LiquidTemplate("{% part 'message', role: 'user', n: 2 %}Hi{% part 'x' %}!{% endpart %}{% endpart %}",
                                          extensionProfile: .parts)
        let report = try await LiquidEngine().renderReport(template, options: .init(recordParts: .init()))
        let parts = try #require(report.parts)
        let document = JSON.array(try parts.map { try $0.json })
        let text = try JSONWriter(options: .init(keyOrder: .insertion, numberStyle: .preserved)).writeString(document)
        #expect(text == #"[{"attributes":{"role":"user","n":2},"name":"message","text":"Hi!"},{"attributes":{},"name":"x","parent":0,"text":"!"}]"#)
    }
}
