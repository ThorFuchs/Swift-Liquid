// SPDX-License-Identifier: Apache-2.0
import Liquid
import Testing

private let recording = LiquidOriginRecording()

private func posts(_ entries: [(String, Int64)]) -> LiquidObject {
    let values: [LiquidValue] = entries.enumerated().map { index, entry in
        .object(["title": .string(entry.0), "date": .integer(entry.1), "slug": .string("p\(index)")])
    }
    return ["collections": .object(["posts": .array(values)])]
}

private func render(_ source: String, _ context: LiquidObject, partials: [String: String] = [:],
                    filters: [LiquidFilter] = []) async throws -> (String, LiquidOriginMap) {
    let engine = try LiquidEngine(filters: filters)
    let template = try LiquidTemplate(source)
    let options = LiquidReportOptions(composition: partials.isEmpty ? .none : .lazySources(partials, resolver: nil),
                                      recordOrigins: recording)
    let report = try await engine.renderReport(template, context: context, options: options)
    let plain = try await engine.renderReport(template, context: context,
        options: LiquidReportOptions(composition: partials.isEmpty ? .none : .lazySources(partials, resolver: nil)))
    #expect(plain.origins == nil)
    #expect(report.output.utf8.elementsEqual(plain.output.utf8), "Recording changed the output")
    let map = try #require(report.origins)
    var offset = 0
    for segment in map.segments {
        #expect(segment.output.lowerBound == offset)
        offset = segment.output.upperBound
    }
    #expect(offset == report.output.utf8.count, "Segments must cover the output without gaps")
    return (report.output, map)
}

/// The segments whose output bytes spell `text`, in output order.
private func segments(spelling text: String, in output: String, _ map: LiquidOriginMap) -> [LiquidOutputSegment] {
    let bytes = Array(output.utf8)
    return map.segments.filter { String(decoding: bytes[$0.output], as: UTF8.self) == text }
}

private func path(_ string: String) -> LiquidFieldPath {
    // "collections.posts[1].title"
    var root = ""
    var steps: [LiquidFieldPath.Step] = []
    var current = ""
    var index = string.startIndex
    func flush() {
        guard !current.isEmpty else { return }
        if root.isEmpty { root = current } else { steps.append(.key(current)) }
        current = ""
    }
    while index < string.endIndex {
        let character = string[index]
        if character == "." { flush() }
        else if character == "[" {
            flush()
            let close = string[index...].firstIndex(of: "]")!
            steps.append(.index(Int64(string[string.index(after: index)..<close])!))
            index = close
        } else { current.append(character) }
        index = string.index(after: index)
    }
    flush()
    return LiquidFieldPath(root, steps: steps)
}

@Suite("Output origin recording", .liquidTimeLimit(.minutes(1)))
struct OriginRecordingTests {
    @Test func duplicateTitlesNameTheirOwnEntry() async throws {
        let context = posts([("Same", 1), ("Same", 2), ("Other", 3)])
        let (output, map) = try await render("{% for p in collections.posts %}<h2>{{ p.title }}</h2>{% endfor %}", context)
        let titles = segments(spelling: "Same", in: output, map)
        #expect(titles.map(\.inputs) == [.value(path("collections.posts[0].title")), .value(path("collections.posts[1].title"))])
        #expect(titles.allSatisfy { $0.source?.template == .root })
    }

    @Test func structuralFiltersAndLoopSlicesKeepElementPaths() async throws {
        let context = posts([("A", 3), ("B", 1), ("C", 4), ("D", 2), ("E", 5)])
        let source = """
        {% assign sorted = collections.posts | sort: "date" | reverse %}\
        {% for p in sorted offset: 1 limit: 2 %}[{{ p.title }}]{% endfor %}\
        {% assign chosen = collections.posts | where: "slug", "p3" %}{% for p in chosen %}<{{ p.title }}>{% endfor %}\
        {% for p in collections.posts reversed limit: 2 %}({{ p.title }}){% endfor %}
        """
        let (output, map) = try await render(source, context)
        #expect(output == "[C][A]<D>(B)(A)")
        // sorted by date descending: E C A D B; offset 1 limit 2 -> C, A
        #expect(segments(spelling: "C", in: output, map).map(\.inputs) == [.value(path("collections.posts[2].title"))])
        #expect(segments(spelling: "D", in: output, map).map(\.inputs) == [.value(path("collections.posts[3].title"))])
        // reversed applies after limit: posts[0..<2] reversed -> B, A
        #expect(segments(spelling: "B", in: output, map).map(\.inputs) == [.value(path("collections.posts[1].title"))])
        #expect(segments(spelling: "A", in: output, map).map(\.inputs) == [
            .value(path("collections.posts[0].title")), .value(path("collections.posts[0].title")),
        ])
    }

    @Test func rejectFindFirstAndLastAreElementPrecise() async throws {
        let context = posts([("A", 1), ("B", 2), ("C", 3)])
        let source = """
        {% assign rest = collections.posts | reject: "slug", "p0" %}{{ rest.first.title }}|\
        {% assign found = collections.posts | find: "slug", "p2" %}{{ found.title }}|\
        {{ collections.posts | last | map: "title" }}
        """
        let (output, map) = try await render(source, context)
        #expect(output == "B|C|C")
        #expect(segments(spelling: "B", in: output, map).map(\.inputs) == [.value(path("collections.posts[1].title"))])
        #expect(segments(spelling: "C", in: output, map).first?.inputs == .value(path("collections.posts[2].title")))
    }

    @Test func identicalEntriesNameAllCandidates() async throws {
        let (output, map) = try await render("{% assign s = list | sort %}{{ s[0] }}", ["list": .array(["x", "x"])])
        #expect(output == "x")
        #expect(map.segments.first?.inputs == .derived([path("list[0]"), path("list[1]")], complete: true))
    }

    @Test func includedTemplateNamesItselfAndTheEntry() async throws {
        let context = posts([("A", 1), ("B", 2)])
        let source = "{% for p in collections.posts %}{% render 'card', post: p %}{% endfor %}{% render 'card' for collections.posts as post %}"
        let partials = ["card": "<b>{{ post.title }}</b>"]
        let (output, map) = try await render(source, context, partials: partials)
        #expect(output == "<b>A</b><b>B</b><b>A</b><b>B</b>")
        let b = segments(spelling: "B", in: output, map)
        #expect(b.map(\.inputs) == [.value(path("collections.posts[1].title")), .value(path("collections.posts[1].title"))])
        #expect(b.allSatisfy { $0.source?.template == .partial("card") })
        #expect(b.allSatisfy { $0.includeStack.count == 1 && $0.includeStack[0].template == .root })
        let bytes = Array(source.utf8)
        #expect(b.first.map { String(decoding: bytes[$0.includeStack[0].utf8], as: UTF8.self) } == "{% render 'card', post: p %}")
        let tag = segments(spelling: "<b>", in: output, map).first
        #expect(tag?.inputs == LiquidSegmentInputs.none)
        #expect(tag?.source?.utf8 == 0..<3)
    }

    @Test func includeSharesScopeAndForIterates() async throws {
        let context = posts([("A", 1), ("B", 2)])
        let source = "{% include 'row' for collections.posts as post %}{% assign post = collections.posts[1] %}{% include 'row' %}"
        let (output, map) = try await render(source, context, partials: ["row": "{{ post.title }};"])
        #expect(output == "A;B;B;")
        #expect(segments(spelling: "B", in: output, map).map(\.inputs) == [
            .value(path("collections.posts[1].title")), .value(path("collections.posts[1].title")),
        ])
    }

    @Test func fixedTextHasSourceButNoInput() async throws {
        let source = "Hello {%- if true -%}  world  {%- endif -%}!"
        let (output, map) = try await render(source, [:])
        #expect(output == "Helloworld!")
        let bytes = Array(source.utf8)
        for segment in map.segments {
            #expect(segment.inputs == LiquidSegmentInputs.none)
            let source = try #require(segment.source)
            #expect(String(decoding: bytes[source.utf8], as: UTF8.self) ==
                    String(decoding: Array(output.utf8)[segment.output], as: UTF8.self))
        }
    }

    @Test func lookupFilterContinuesTheDeclaredPath() async throws {
        let authors: [LiquidValue] = [.object(["id": "ada", "name": "Ada"]), .object(["id": "bob", "name": "Bob"])]
        let context: LiquidObject = [
            "collections": .object(["authors": .array(authors), "posts": .array([.object(["author": "bob"])])]),
        ]
        let lookup = LiquidFilter.resolving("content_ref") { input, arguments, _ in
            guard case .string(let id) = input, case .string(let collection)? = arguments.first else { return .init(.null) }
            for (index, author) in authors.enumerated() {
                if case .object(let object) = author, object["id"] == .string(id) {
                    return LiquidFilterResult(author, origin: .path(LiquidFieldPath("collections", .key(collection), .index(Int64(index)))))
                }
            }
            return LiquidFilterResult(.null, origin: .none)
        }
        let source = "{% for entry in collections.posts %}{% assign author = entry.author | content_ref: 'authors' %}{{ author.name }}{% endfor %}"
        let (output, map) = try await render(source, context, filters: [lookup])
        #expect(output == "Bob")
        #expect(map.segments.map(\.inputs) == [.value(path("collections.authors[1].name"))])
    }

    @Test func changingFiltersNameAllInputsAndUndeclaredFiltersAreUnknown() async throws {
        let shout = LiquidFilter("shout") { input, _, _ in input }
        let context: LiquidObject = ["page": .object(["title": "A & B", "suffix": "!"])]
        let source = "{{ page.title | escape }}|{{ page.title | append: page.suffix }}|{{ page.title | shout }}"
        let (output, map) = try await render(source, context, filters: [shout])
        #expect(output == "A &amp; B|A & B!|A & B")
        let inputs = map.segments.map(\.inputs).filter { $0 != .none }
        #expect(inputs == [
            .derived([path("page.title")], complete: true),
            .derived([path("page.title"), path("page.suffix")], complete: true),
            .unknown(known: [path("page.title")]),
        ])
    }

    @Test func capturedTextKeepsItsOwnOrigins() async throws {
        let context: LiquidObject = ["page": .object(["title": "T"])]
        let source = "{% capture heading %}<h1>{{ page.title }}</h1>{% endcapture %}{{ heading }}{{ heading | upcase }}"
        let (output, map) = try await render(source, context)
        #expect(output == "<h1>T</h1><H1>T</H1>")
        #expect(map.segments.map(\.inputs) == [.none, .value(path("page.title")), .none,
                                               .derived([path("page.title")], complete: true)])
        let bytes = Array(source.utf8)
        #expect(map.segments[0].source.map { String(decoding: bytes[$0.utf8], as: UTF8.self) } == "<h1>")
    }

    @Test func blankSuppressionAndRecoveredErrorsStayConsistent() async throws {
        let context: LiquidObject = ["n": 0]
        let template = try LiquidTemplate("{% for i in (1..2) %} {% endfor %}a{{ 1 | divided_by: n }}b")
        let report = try await LiquidEngine().renderReport(template, context: context,
            options: LiquidReportOptions(policy: .recover, recordOrigins: recording))
        let map = try #require(report.origins)
        #expect(map.segments.reduce(0) { $0 + $1.output.count } == report.output.utf8.count)
        #expect(map.segments.count == 3)
        #expect(map.segments[1].inputs == LiquidSegmentInputs.none)
    }

    @Test func segmentLimitTruncatesHonestly() async throws {
        let template = try LiquidTemplate("{% for i in (1..10) %}x{{ i }}{% endfor %}")
        let report = try await LiquidEngine().renderReport(template,
            options: LiquidReportOptions(recordOrigins: LiquidOriginRecording(maxSegments: 4)))
        let map = try #require(report.origins)
        #expect(map.isTruncated)
        #expect(map.segments.count == 5)
        #expect(map.segments.last?.inputs == .unrecorded)
        #expect(map.segments.last?.output.upperBound == report.output.utf8.count)
        #expect(map.segment(at: 1)?.inputs == LiquidSegmentInputs.none)
        #expect(map.segments(overlapping: 0..<3).count == 3)
    }

    @Test func filtersInTheLoopTagKeepElementPaths() async throws {
        let context = posts([("C", 1), ("A", 2), ("B", 3)])
        let source = """
        {% for p in collections.posts | sort: 'title' %}{{ p.title }}{% endfor %}|\
        {% for p in collections.posts | reverse | where: 'slug', 'p1' %}{{ p.title }}{% endfor %}
        """
        let (output, map) = try await render(source, context)
        #expect(output == "ABC|A")
        #expect(segments(spelling: "B", in: output, map).map(\.inputs) == [.value(path("collections.posts[2].title"))])
        #expect(segments(spelling: "A", in: output, map).map(\.inputs) == [
            .value(path("collections.posts[1].title")), .value(path("collections.posts[1].title")),
        ])
    }

    @Test func tablerowCellsNameTheirEntryAndMarkupItsTag() async throws {
        let context = posts([("A", 1), ("B", 2)])
        let source = "{% tablerow p in collections.posts offset: 1 %}{{ p.title }}{% endtablerow %}"
        let (output, map) = try await render(source, context)
        #expect(output == "<tr class=\"row1\">\n<td class=\"col1\">B</td></tr>\n")
        #expect(segments(spelling: "B", in: output, map).map(\.inputs) == [.value(path("collections.posts[1].title"))])
        let tag = map.segments.first
        #expect(tag?.inputs == LiquidSegmentInputs.none)
        let bytes = Array(source.utf8)
        #expect(tag?.source.map { String(decoding: bytes[$0.utf8], as: UTF8.self) } == "{% tablerow p in collections.posts offset: 1 %}")
        let (empty, emptyMap) = try await render("{% tablerow p in collections.posts %}x{% endtablerow %}",
                                                 ["collections": .object(["posts": .array([])])])
        #expect(empty == "<tr class=\"row1\">\n</tr>\n")
        #expect(emptyMap.segments.map(\.inputs) == [LiquidSegmentInputs.none])
        #expect(emptyMap.segments.first?.source != nil)
    }

    @Test func cycleNamesTheChosenItem() async throws {
        let context: LiquidObject = ["page": .object(["title": "T"])]
        let source = "{% for i in (1..2) %}{% cycle page.title, 'b' %}{% endfor %}"
        let (output, map) = try await render(source, context)
        #expect(output == "Tb")
        #expect(map.segments.map(\.inputs) == [.value(path("page.title")), LiquidSegmentInputs.none])
        let bytes = Array(source.utf8)
        #expect(map.segments.allSatisfy { $0.source.map { String(decoding: bytes[$0.utf8], as: UTF8.self) } == "{% cycle page.title, 'b' %}" })
    }

    @Test func objectLoopKeysDeriveFromTheObject() async throws {
        let context: LiquidObject = ["entry": .object(["title": "T"])]
        let (output, map) = try await render("{% for kv in entry %}{{ kv[0] }}={{ kv[1] }}{% endfor %}", context)
        #expect(output == "title=T")
        #expect(map.segments.map(\.inputs) == [.derived([path("entry")], complete: true), .none, .value(path("entry.title"))])
    }

    @Test func candidatesKeepFurtherStepsAndCollapseWhenSame() async throws {
        let source = """
        {% assign twice = collections.posts | concat: collections.posts %}{{ twice[1].title }}|\
        {% assign same = list | sort %}{{ same[0].name }}
        """
        let entry: LiquidValue = .object(["name": "N"])
        let data: LiquidObject = [
            "collections": .object(["posts": .array([.object(["title": "A"])])]),
            "list": .array([entry, entry]),
        ]
        let (output, map) = try await render(source, data)
        #expect(output == "A|N")
        #expect(segments(spelling: "A", in: output, map).map(\.inputs) == [.value(path("collections.posts[0].title"))])
        #expect(segments(spelling: "N", in: output, map).map(\.inputs) == [
            .derived([path("list[0].name"), path("list[1].name")], complete: true),
        ])
    }
}
