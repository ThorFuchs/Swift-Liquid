// SPDX-License-Identifier: Apache-2.0
import Liquid
import Testing

private func text(_ source: String, _ range: LiquidSourceRange?) -> String? {
    guard let range else { return nil }
    let bytes = Array(source.utf8)
    return String(decoding: bytes[range.utf8], as: UTF8.self)
}

@Suite("Field-read inspection", .liquidTimeLimit(.minutes(1)))
struct FieldReadInspectionTests {
    @Test func pathsRangesAndDynamicSteps() throws {
        let source = "<h1>{{ post.author.name | escape }}</h1>{{ post[key] }}{{ posts[1][\"title\"] }}{{ post . title }}"
        let result = try LiquidEngine().inspectFieldReads(template: source)
        #expect(result.reads.map(\.path.description) == ["post.author.name", "post[*]", "key", "posts[1].title", "post.title"])
        #expect(result.reads.map { text(source, $0.range) } == ["post.author.name", "post[key]", "key", "posts[1][\"title\"]", "post . title"])
        #expect(result.reads.map { text(source, $0.rootRange) } == ["post", "post", "key", "posts", "post"])
        #expect(result.reads[1].path.steps == [.dynamic])
        #expect(result.reads[2].role == .dynamicKey)
        #expect(result.reads.allSatisfy { $0.binding == .input })
        #expect(result.reads[0].role == .output)
    }

    @Test func rangesAreUTF8BytesAfterMultibyteText() throws {
        let source = "Grüße 👋 {{ user.name }}"
        let read = try #require(LiquidEngine().inspectFieldReads(template: source).reads.first)
        let start = source.utf8.count - "user.name }}".utf8.count
        #expect(read.range?.utf8 == start..<(start + 9))
        #expect(read.range?.template == .root)
    }

    @Test func localsLoopVariablesAndLoopObjects() throws {
        let source = """
        {% assign title = page.title | upcase %}{{ title }}
        {% for p in site.posts | sort: "date" limit: max %}{{ p.title }}{{ forloop.index }}{% endfor %}
        {{ p }}{% capture body %}{{ page.body }}{% endcapture %}{{ body }}{% increment n %}{{ n }}
        """
        let result = try LiquidEngine().inspectFieldReads(template: source)
        let paths = result.reads.map(\.path.description)
        #expect(paths == ["page.title", "title", "site.posts", "max", "p.title", "forloop.index", "p", "page.body", "body", "n"])
        let byPath = Dictionary(result.reads.map { ($0.path.description, $0) }, uniquingKeysWith: { first, _ in first })
        #expect(byPath["title"]?.binding == .local(bindingIndices: [0]))
        #expect(byPath["p.title"]?.binding == .loopVariable(bindingIndex: 1))
        #expect(byPath["forloop.index"]?.binding == .loopObject)
        #expect(byPath["p"]?.binding == .input)
        #expect(byPath["body"]?.binding == .local(bindingIndices: [2]))
        #expect(byPath["n"]?.binding == .local(bindingIndices: [3]))
        #expect(byPath["site.posts"]?.role == .loopCollection)
        #expect(byPath["max"]?.role == .loopBound)

        #expect(result.bindings.map(\.name) == ["title", "p", "body", "n"])
        #expect(result.bindings.map(\.kind) == [.assign, .forLoop, .capture, .counter])
        #expect(result.bindings[0].value == .path(LiquidFieldPath("page", .key("title"))))
        #expect(result.bindings[0].filters == [LiquidFilterStep(name: "upcase", positional: [], named: [])])
        #expect(result.bindings[1].value == .path(LiquidFieldPath("site", .key("posts"))))
        #expect(result.bindings[1].filters.map(\.name) == ["sort"])
        #expect(result.bindings[1].filters[0].positional == [.literal(.string("date"))])
        #expect(result.bindings[1].sources.map(\.description) == ["site.posts", "max"])
        #expect(text(source, result.bindings[0].range) == "{% assign title = page.title | upcase %}")
        #expect(text(source, result.bindings[1].range)?.hasPrefix("{% for p in") == true)
        #expect(text(source, result.bindings[2].range) == "{% capture body %}")
    }

    @Test func filterChainsKeepFixedArgumentsInOrder() throws {
        let source = "{% assign author = entry.author | content_ref: \"authors\", depth: 2 | map: \"name\" %}{{ author }}"
        let binding = try #require(LiquidEngine().inspectFieldReads(template: source).bindings.first)
        #expect(binding.value == .path(LiquidFieldPath("entry", .key("author"))))
        #expect(binding.filters.map(\.name) == ["content_ref", "map"])
        #expect(binding.filters[0].positional == [.literal(.string("authors"))])
        #expect(binding.filters[0].named.map(\.name) == ["depth"])
        #expect(binding.filters[0].named.first?.value == .literal(.integer(2)))
        #expect(binding.filters[1].positional == [.literal(.string("name"))])
    }

    @Test func assignmentsInOneBranchAreMaybeLocal() throws {
        let source = """
        {% if a %}{% assign x = 1 %}{% else %}{% assign x = 2 %}{% endif %}{{ x }}
        {% if b %}{% assign y = 1 %}{% endif %}{{ y }}
        {% case c %}{% when 1 %}{% assign z = 1 %}{% endcase %}{{ z }}
        {% for i in list %}{{ w }}{% assign w = i %}{% endfor %}{{ w }}
        {% for i in list %}{% assign v = i %}{% else %}{% assign v = 0 %}{% endfor %}{{ v }}
        """
        let result = try LiquidEngine().inspectFieldReads(template: source)
        func bindings(_ root: String) -> [LiquidFieldRead.Binding] {
            result.reads.filter { $0.path.root == root }.map(\.binding)
        }
        #expect(bindings("x") == [.local(bindingIndices: [0, 1])])
        #expect(bindings("y") == [.maybeLocal(bindingIndices: [2])])
        #expect(bindings("z") == [.maybeLocal(bindingIndices: [3])])
        // Inside the loop body, w is assigned by an earlier iteration only.
        #expect(bindings("w") == [.maybeLocal(bindingIndices: [5]), .maybeLocal(bindingIndices: [5])])
        #expect(bindings("v") == [.local(bindingIndices: [7, 8])])
    }

    @Test func partialCallsMapParametersToPaths() throws {
        let source = """
        {% render 'byline', name: author.name, size: 2 %}{% render 'card' with entry as post %}\
        {% render 'item' for site.posts %}{% include dynamic_name %}
        """
        let result = try LiquidEngine().inspectFieldReads(template: source)
        #expect(result.partialCalls.count == 4)
        let byline = result.partialCalls[0]
        #expect(byline.kind == .render && byline.name == .literal("byline"))
        #expect(byline.arguments.map(\.name) == ["name", "size"])
        #expect(byline.arguments[0].value == .path(LiquidFieldPath("author", .key("name"))))
        #expect(byline.arguments[1].value == .literal(.integer(2)))
        #expect(text(source, byline.range) == "{% render 'byline', name: author.name, size: 2 %}")
        #expect(result.partialCalls[1].with == LiquidPartialArgument(name: "post", value: .path(LiquidFieldPath("entry")), filters: []))
        let item = try #require(result.partialCalls[2].for)
        #expect(item.name == "item")
        #expect(item.value == .path(LiquidFieldPath("site", .key("posts"))))
        #expect(item.filters.isEmpty)
        #expect(result.partialCalls[3].kind == .include)
        #expect(result.partialCalls[3].name == .dynamic(.path(LiquidFieldPath("dynamic_name"))))
        #expect(result.reads.first { $0.path.root == "dynamic_name" }?.role == .partialName)
        #expect(result.reads.first { $0.path.root == "author" }?.role == .partialArgument)
    }

    @Test func rawCommentsAndLiquidTagsAreHandled() throws {
        let source = """
        {% raw %}{{ not.read }}{% endraw %}{% comment %}{{ hidden }}{% endcomment %}{% # note: {{ x }} %}
        {%- liquid
          assign total = cart.total
          # {{ skip }}
          echo total | plus: tax.rate
        -%}
        """
        let result = try LiquidEngine().inspectFieldReads(template: source)
        #expect(result.reads.map(\.path.description) == ["cart.total", "total", "tax.rate"])
        #expect(result.reads.map { text(source, $0.range) } == ["cart.total", "total", "tax.rate"])
        #expect(text(source, result.bindings.first?.range) == "assign total = cart.total")
    }

    @Test func everySyntaxModeLocatesReads() throws {
        let source = "{% if user.admin and items.size > 0 %}{{ items.first.name | default: fallback.name }}{% endif %}"
        for mode in [LiquidSyntaxMode.lax, .strict, .strict2] {
            let result = try LiquidEngine().inspectFieldReads(template: source, syntaxMode: mode)
            #expect(result.reads.map(\.path.description) == ["user.admin", "items.size", "items.first.name", "fallback.name"])
            #expect(result.reads.allSatisfy { $0.range != nil })
            #expect(result.reads.map(\.role) == [.condition, .condition, .output, .filterArgument])
        }
    }
}
