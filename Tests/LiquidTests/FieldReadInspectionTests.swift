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
        #expect(result.partialCalls[1].with == LiquidPartialArgument(name: "post", value: .path(LiquidFieldPath("entry")), filters: [], valueRead: 1))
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

    // Thorsten's review cases: conditions, when values and loop bounds are
    // located inside their own tag, never at an earlier spelling of the path.
    private func line(_ source: String, _ range: LiquidSourceRange?) -> Int? {
        guard let range else { return nil }
        return Array(source.utf8)[..<range.utf8.lowerBound].filter { $0 == 10 }.count + 1
    }

    @Test func elsifConditionIsLocatedInItsOwnTag() throws {
        let source = "{% if a %}{% assign t = 1 %}\n{{ t }}\n{% elsif t %}{% endif %}"
        let reads = try LiquidEngine().inspectFieldReads(template: source).reads.filter { $0.path.root == "t" }
        #expect(reads.map { line(source, $0.range) } == [2, 3])
        #expect(reads.map(\.role) == [.output, .condition])
        #expect(reads.map(\.binding) == [.local(bindingIndices: [0]), .input])
    }

    @Test func whenValueIsLocatedInItsOwnTag() throws {
        let source = "{% case a %}{% when 1 %}{% assign t = 1 %}\n{{ t }}\n{% when t, u %}{{ u }}{% endcase %}"
        let reads = try LiquidEngine().inspectFieldReads(template: source).reads
        let t = reads.filter { $0.path.root == "t" }
        #expect(t.map { line(source, $0.range) } == [2, 3])
        #expect(t.map(\.role) == [.output, .condition])
        #expect(t.map(\.binding) == [.local(bindingIndices: [0]), .input])
        // Values sharing one when tag read once, and the body is walked once.
        #expect(reads.filter { $0.path.root == "u" }.map(\.role) == [.condition, .output])
    }

    @Test func loopBoundsAndKeywordsStayInTheirTag() throws {
        let source = "{% for p in posts offset: o limit: l %}{% endfor %}\n{{ o }}{{ l }}"
        let reads = try LiquidEngine().inspectFieldReads(template: source).reads
        #expect(reads.map(\.path.description) == ["posts", "o", "l", "o", "l"])
        #expect(reads.map { line(source, $0.range) } == [1, 1, 1, 2, 2])
        #expect(reads.map(\.role) == [.loopCollection, .loopBound, .loopBound, .output, .output])

        let keyword = "{% for p in posts reversed %}{% endfor %}\n{{ reversed }}"
        let read = try #require(LiquidEngine().inspectFieldReads(template: keyword).reads.last)
        #expect(read.path.description == "reversed")
        #expect(line(keyword, read.range) == 2)
        #expect(text(keyword, read.range) == "reversed")
    }

    @Test func ambiguousSpellingsInOneTagStayUnlocated() throws {
        // `{% unless %}` with elsif is rewritten to `if not`; the condition is
        // still located in the unless tag.
        let source = "{% unless a %}x{% elsif b %}y{% endunless %}"
        let reads = try LiquidEngine().inspectFieldReads(template: source).reads
        #expect(reads.map { text(source, $0.range) } == ["a", "b"])
    }

    @Test func bindingsAndArgumentsPointAtTheirValueRead() throws {
        let source = """
        {% assign s = p.items | sort %}{% for i in s %}{% endfor %}{% assign n = 1 %}
        {% render 'card', entry: post.author, size: 2 %}
        """
        let result = try LiquidEngine().inspectFieldReads(template: source)
        let assign = try #require(result.bindings.first)
        #expect(assign.valueRead.map { result.reads[$0].path.description } == "p.items")
        #expect(result.bindings[1].valueRead.map { result.reads[$0].path.description } == "s")
        #expect(result.bindings[2].valueRead == nil)
        let arguments = try #require(result.partialCalls.first?.arguments)
        #expect(arguments[0].valueRead.map { text(source, result.reads[$0].range) } == "post.author")
        #expect(arguments[1].valueRead == nil)
    }

    @Test func elsifAfterElseDoesNotShiftLaterConditions() throws {
        // The parser drops the first block's elsif after else; the second
        // block's elsif must still be located in its own tag.
        let source = "{% if a %}{% else %}{% elsif b %}{% endif %}\n{% if c %}{% elsif b %}{{ b }}{% endif %}"
        let reads = try LiquidEngine().inspectFieldReads(template: source).reads.filter { $0.path.root == "b" }
        #expect(reads.map(\.role) == [.condition, .output])
        #expect(reads.map { line(source, $0.range) } == [2, 2])
        let second = source.utf8.count - "b %}{{ b }}{% endif %}".utf8.count
        #expect(reads.first?.range?.utf8 == second..<(second + 1))
    }

    @Test func discardedContentClaimsNoSpelling() throws {
        // Content the parser drops (an elsif or second else after else, text
        // before the first when) has no node, so it must not take the read of
        // the next line.
        let sources = [
            "{% if a %}1{% else %}2{% elsif c %}{{ q }}{% endif %}\n{{ q }}",
            "{% if a %}1{% else %}2{% else %}{{ q }}{% endif %}\n{{ q }}",
            "{% case a %}{{ q }}{% when 1 %}1{% endcase %}\n{{ q }}",
        ]
        for source in sources {
            let reads = try LiquidEngine().inspectFieldReads(template: source).reads.filter { $0.path.root == "q" }
            #expect(reads.count == 1)
            #expect(reads.map { line(source, $0.range) } == [2])
        }
    }

    @Test func bindingsAndCallsInDiscardedContentDoNotShift() throws {
        let source = """
        {% if a %}{% else %}{% else %}{% assign t = x %}{% render 'a' %}{% endif %}
        {% assign t = y %}{% render 'b' %}{% capture c %}{% endcapture %}{% increment n %}
        """
        let result = try LiquidEngine().inspectFieldReads(template: source)
        #expect(result.bindings.map(\.name) == ["t", "c", "n"])
        #expect(result.bindings.map { text(source, $0.range) } == [
            "{% assign t = y %}", "{% capture c %}", "{% increment n %}",
        ])
        #expect(result.partialCalls.map { text(source, $0.range) } == ["{% render 'b' %}"])
        #expect(result.reads.map(\.path.description) == ["a", "y"])
        #expect(result.reads.map { line(source, $0.range) } == [1, 2])
    }
}
