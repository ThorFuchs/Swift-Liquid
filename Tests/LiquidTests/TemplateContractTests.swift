// SPDX-License-Identifier: Apache-2.0
import JSON
import Liquid
import Testing

private func text(_ source: String, _ range: LiquidSourceRange?) -> String? {
    guard let range else { return nil }
    return String(decoding: Array(source.utf8)[range.utf8], as: UTF8.self)
}

private func check(_ source: String, _ environment: LiquidContractEnvironment = .init()) throws -> [LiquidContractFinding] {
    try LiquidEngine().checkContract(LiquidTemplate(source), in: environment)
}

private func rules(_ findings: [LiquidContractFinding]) -> [String] { findings.map(\.rule.rawValue) }

private let postSchema = try! JSON.parse("""
{"type": "object", "additionalProperties": false, "required": ["title"],
 "properties": {"title": {"type": "string"}, "draft": {"type": "boolean"},
  "tags": {"type": "array", "items": {"type": "string"}},
  "author": {"$ref": "#/$defs/person"}},
 "$defs": {"person": {"type": "object", "additionalProperties": false,
  "properties": {"name": {"type": "string"}, "email": {"type": "string"}}}}}
""")

private let card = """
{% doc %}
  Card for one post.

  @param {post} entry - The post
    shown in full.
  @param {string} [variant="compact"] - Layout
  @param {number} [limit=3]
  @param {string[]} [tags]
  @param [untyped]
  @slot footer - Below the card
  @deprecated Use teaser instead.
  @example
    {% render 'card', entry: post %}
{% enddoc %}
<h2>{{ entry.title }}</h2>{{ variant }}{{ limit }}{{ tags }}{{ untyped }}
"""

@Suite("Template contracts", .liquidTimeLimit(.minutes(1)))
struct TemplateContractTests {
    @Test func readsShopifyLiquidDocWithExtensions() throws {
        let contract = try #require(try LiquidEngine().inspectContract(template: card))
        #expect(contract.summary == "Card for one post.")
        #expect(contract.parameters.map(\.name) == ["entry", "variant", "limit", "tags", "untyped"])
        #expect(contract.parameters.map(\.type) == [.named("post"), .string, .number, .array(.string), nil])
        #expect(contract.parameters.map(\.isRequired) == [true, false, false, false, false])
        #expect(contract.parameters.map(\.defaultValue) == [nil, .string("compact"), .integer(3), nil, nil])
        #expect(contract.parameters[0].summary == "The post\nshown in full.")
        #expect(text(card, contract.parameters[1].range) == "@param {string} [variant=\"compact\"] - Layout")
        #expect(contract.slots.map(\.name) == ["footer"])
        #expect(contract.slots[0].summary == "Below the card")
        #expect(contract.annotations.map(\.name) == ["deprecated"])
        #expect(contract.annotations[0].text == "Use teaser instead.")
        #expect(contract.examples == ["{% render 'card', entry: post %}"])
        #expect(text(card, contract.range)?.hasPrefix("{% doc %}") == true)
    }

    @Test func templateWithoutDocHasNoContract() throws {
        #expect(try LiquidEngine().inspectContract(template: "{% comment %}{% doc %}@param x{% enddoc %}{% endcomment %}{{ x }}") == nil)
        #expect(try check("{{ anything }}").isEmpty)
    }

    @Test func descriptionAnnotationAndTrimmedDelimiters() throws {
        let source = "{%- doc -%}\n@description Shows a price.\n@param {number} amount\n{%- enddoc -%}{{ amount }}"
        let contract = try #require(try LiquidEngine().inspectContract(template: source))
        #expect(contract.summary == "Shows a price.")
        #expect(contract.parameters.map(\.name) == ["amount"])
    }

    @Test func contractProblems() throws {
        let source = """
        {% doc %}
        @param {string title
        @param {number} n
        @param {number} n
        @param {string[][]} grid
        @param {number} [count="many"]
        @param {string} [open
        @param
        {% enddoc %}{% doc %}{% enddoc %}{{ n }}{{ grid }}{{ count }}
        """
        let findings = try check(source)
        #expect(rules(findings) == ["contract.malformed_parameter", "contract.duplicate_parameter", "contract.invalid_type",
                                    "contract.invalid_default", "contract.malformed_parameter", "contract.malformed_parameter",
                                    "contract.duplicate_doc"])
        #expect(findings.allSatisfy { $0.severity == ($0.rule == .duplicateDoc ? .warning : .error) })
    }

    @Test func undeclaredUnusedAndGlobals() throws {
        let source = "{% doc %}@param {string} title\n@param {string} unused{% enddoc %}{{ title }}{{ author }}{{ author.name }}{{ site.name }}"
        let findings = try check(source, .init(globals: ["site"]))
        #expect(rules(findings) == ["contract.unused_parameter", "contract.undeclared_input"])
        #expect(findings.allSatisfy { $0.severity == .warning })
        #expect(text(source, findings[1].range) == "author")
        let strict = try check(source, .init(globals: ["site"], strict: true))
        #expect(strict.allSatisfy { $0.severity == .error })
    }

    @Test func includeKeepsParametersUsed() throws {
        #expect(try check("{% doc %}@param {string} title{% enddoc %}{% include 'header' %}").isEmpty)
    }

    @Test func fieldsAreCheckedAgainstNamedSchemas() throws {
        let source = """
        {% doc %}@param {post} entry{% enddoc %}{{ entry.title }}{{ entry.titel }}{{ entry.author.name }}
        {{ entry.author.mail }}{{ entry.tags.size }}{{ entry.tags.first }}{{ entry.title.size }}{{ entry[key] }}
        {% for tag in entry.tags %}{{ tag.label }}{% endfor %}{% assign who = entry.author %}{{ who.nme }}
        """
        let findings = try check(source, .init(namedTypes: ["post": postSchema], globals: ["key"]))
        #expect(rules(findings) == ["contract.unknown_field", "contract.unknown_field", "contract.type_misuse", "contract.unknown_field"])
        #expect(findings.map { text(source, $0.range) } == ["entry.titel", "entry.author.mail", "tag.label", "who.nme"])
        #expect(findings[0].message == "'entry' has no field 'titel' in schema 'post'.")
        #expect(findings[0].severity == .error)
    }

    @Test func openSchemasWarnAndUnknownTypesAreReportedOnce() throws {
        let open = try JSON.parse(#"{"type": "object", "properties": {"title": {"type": "string"}}}"#)
        let source = "{% doc %}@param {page} p\n@param {product} a\n@param {product[]} b{% enddoc %}{{ p.subtitle }}{{ a.x }}{{ b }}"
        let findings = try check(source, .init(namedTypes: ["page": open]))
        #expect(rules(findings) == ["contract.invalid_type", "contract.unknown_field"])
        #expect(findings.map(\.severity) == [.warning, .warning])
    }

    @Test func namedSchemasValidateDefaultsAndLiteralArguments() throws {
        let status = try JSON.parse(#"{"enum": ["draft", "published"]}"#)
        let badge = "{% doc %}@param {status} [state=\"archived\"]\n@param {status} [other=\"draft\"]{% enddoc %}{{ state }}{{ other }}"
        let own = try check(badge, .init(namedTypes: ["status": status]))
        #expect(rules(own) == ["contract.invalid_default"])
        #expect(own[0].message == "The default of 'state' is not valid for schema 'status'.")
        let caller = "{% render 'badge', state: 'gone' %}{% render 'badge', state: 'published' %}"
        let calls = try check(caller, .init(namedTypes: ["status": status], partials: ["badge": badge]))
        #expect(calls.map(\.message) == ["Argument 'state' of 'badge' is not valid for schema 'status'."])
    }

    @Test func invalidSchemasAreReported() throws {
        let broken = try JSON.parse(#"{"type": 12}"#)
        let findings = try check("{% doc %}@param {post} p{% enddoc %}{{ p.anything }}", .init(namedTypes: ["post": broken]))
        #expect(rules(findings) == ["contract.invalid_type"])
        #expect(findings[0].severity == .error)
    }

    @Test func loopsOverScalarsAreMisuse() throws {
        let findings = try check("{% doc %}@param {string} s\n@param {object} o{% enddoc %}{% for c in s %}{% endfor %}{% for x in o %}{% endfor %}{{ s.size }}")
        #expect(rules(findings) == ["contract.type_misuse"])
    }

    @Test func renderCallsAreCheckedAgainstThePartialContract() throws {
        let source = """
        {% doc %}@param {post} post
        @param {post[]} posts{% enddoc %}
        {% render 'card', entry: post, limit: 'three', titel: 1 %}
        {% render 'card', variant: 'wide' %}
        {% render 'card', entry: post, entry: post %}
        {% render 'card' for posts as entry %}
        {% render 'card' with post as entry %}
        {% render 'card', entry: post.title %}
        {% render 'card', entry: post, limit: post.tags.size, untyped: 'x' %}
        {% render 'other', anything: 1 %}{% include dynamic %}{% include 'card' %}
        """
        let findings = try check(source, .init(namedTypes: ["post": postSchema], globals: ["dynamic"], partials: ["card": card]))
        #expect(rules(findings) == ["contract.argument_type", "contract.unrecognized_argument", "contract.missing_argument",
                                    "contract.duplicate_argument", "contract.argument_type"])
        #expect(findings[0].message == "Argument 'limit' of 'card' must be number, not string.")
        #expect(findings[4].message == "Argument 'entry' of 'card' must be post, not string.")
    }

    @Test func layoutAndEmbedCallsAreCheckedLikeRender() throws {
        let base = """
        {% doc %}
          @param {string} title - Page title
          @param {number} [width]
          @slot header
          @slot default
        {% enddoc %}<h1>{{ title }}</h1>{% block header %}{% endblock %}{% block %}{% endblock %}{{ width }}
        """
        let profile = try LiquidExtensionProfile.combining([.layouts, .parts])
        let page = """
        {% layout 'base', width: 'wide', heading: 'x' %}{% block header %}H{% endblock %}{% block sidebar %}S{% endblock %}
        """
        let environment = LiquidContractEnvironment(partials: ["base": base])
        let findings = try LiquidEngine().checkContract(LiquidTemplate(page, extensionProfile: profile), in: environment)
        // A layout sees the page's variables, so the missing title is not reported.
        #expect(rules(findings) == ["contract.argument_type", "contract.unrecognized_argument", "contract.unknown_slot"])
        #expect(findings[0].message == "Argument 'width' of 'base' must be number, not string.")
        #expect(findings[2].message == "'base' declares no slot 'sidebar'.")
        #expect(text(page, findings[2].range)?.hasPrefix("{% layout 'base'") == true)

        let embed = """
        {% embed 'base', width: 3 %}{% block header %}H{% endblock %}{% block footer %}F{% endblock %}{% endembed %}
        {% embed 'base', title: 'T' %}{% endembed %}{% embed 'other', x: 1 %}{% endembed %}
        """
        let embedded = try LiquidEngine().checkContract(LiquidTemplate(embed, extensionProfile: profile), in: environment)
        #expect(rules(embedded) == ["contract.missing_argument", "contract.unknown_slot"])
        #expect(embedded[0].message == "'base' requires the argument 'title'.")
        #expect(embedded[1].message == "'base' declares no slot 'footer'.")

        let reads = try LiquidEngine().inspectFieldReads(LiquidTemplate(page, extensionProfile: profile))
        #expect(reads.partialCalls.count == 1)
        let call = try #require(reads.partialCalls.first)
        #expect(call.kind == .layout && call.name == .literal("base"))
        #expect(call.arguments.map(\.name) == ["width", "heading"])
        #expect(call.filledSlots == ["header", "sidebar"])
        #expect(call.with == nil && call.for == nil)
    }

    @available(*, deprecated)
    @Test func layoutAndEmbedCallsJoinPartialCallsInSourceOrder() throws {
        let profile = try LiquidExtensionProfile.combining([.layouts])
        let source = "{% render 'a' %}{% embed 'box', x: 1 %}{% block body %}{% render 'b' %}{% endblock %}{% endembed %}"
        let reads = try LiquidEngine().inspectFieldReads(LiquidTemplate(source, extensionProfile: profile))
        #expect(reads.partialCalls.map(\.kind) == [.render, .embed, .render])
        #expect(reads.partialCalls.map(\.filledSlots) == [[], ["body"], []])
        let legacy = reads.layoutCalls
        #expect(legacy.count == 1 && legacy.first?.kind == .embed && legacy.first?.filledSlots == ["body"])
        #expect(legacy.first?.arguments == reads.partialCalls[1].arguments)
    }

    @Test func partsAreDeclaredInTheContract() throws {
        let profile = try LiquidExtensionProfile.combining([.layouts, .parts])
        let source = """
        {% doc %}
          @part hero - Opening section
          @part body
          @part faq
        {% enddoc %}{% part 'hero' %}H{% endpart %}{% part 'body' %}B{% endpart %}{% part 'extra' %}E{% endpart %}
        """
        let template = try LiquidTemplate(source, extensionProfile: profile)
        let contract = try #require(try LiquidEngine().inspectContract(template))
        #expect(contract.parts.map(\.name) == ["hero", "body", "faq"])
        #expect(contract.parts[0].summary == "Opening section")
        #expect(contract.annotations.isEmpty)
        let findings = try LiquidEngine().checkContract(template)
        #expect(rules(findings) == ["contract.unused_part", "contract.undeclared_part"])
        #expect(findings[0].message == "Part 'faq' is declared but never produced.")
        #expect(text(source, findings[1].range)?.hasPrefix("{% part 'extra' %}") == true)

        // A render call may produce the part, so it is not reported as unused.
        let delegated = try LiquidTemplate(source + "{% render 'faq' %}", extensionProfile: profile)
        #expect(rules(try LiquidEngine().checkContract(delegated)) == ["contract.undeclared_part"])
        // Without @part lines, parts are not checked.
        let open = try LiquidTemplate("{% doc %}Page{% enddoc %}{% part 'x' %}X{% endpart %}", extensionProfile: profile)
        #expect(try LiquidEngine().checkContract(open).isEmpty)
    }

    @Test func schemaExport() throws {
        let contract = try #require(try LiquidEngine().inspectContract(template: card))
        let schema = try contract.jsonSchema(namedTypes: ["post": postSchema])
        let object = try #require(schema.objectValue)
        #expect(object["$schema"] == .string("https://json-schema.org/draft/2020-12/schema"))
        #expect(object["required"] == .array([.string("entry")]))
        let properties = try #require(object["properties"]?.objectValue)
        #expect(properties.members.map(\.key.string) == ["entry", "variant", "limit", "tags", "untyped"])
        #expect(properties["entry"]?.objectValue?["$ref"] == .string("#/$defs/post"))
        #expect(properties["variant"]?.objectValue?["default"] == .string("compact"))
        #expect(properties["tags"]?.objectValue?["items"]?.objectValue?["type"] == .string("string"))
        #expect(properties["untyped"]?.objectValue?.members.isEmpty == true)
        #expect(object["$defs"]?.objectValue?["post"] == postSchema)
        let unmapped = try contract.jsonSchema()
        #expect(unmapped.objectValue?["$defs"] == nil)
        #expect(unmapped.objectValue?["properties"]?.objectValue?["entry"]?.objectValue?.members.map(\.key.string) == ["description"])
    }
}
