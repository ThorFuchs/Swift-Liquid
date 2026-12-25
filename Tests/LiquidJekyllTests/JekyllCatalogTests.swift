// SPDX-License-Identifier: Apache-2.0
#if Jekyll
import Foundation
import Liquid
import Testing
@testable import LiquidJekyll

/// One case of the reference catalog as the Ruby lane recorded it.
struct CatalogCase: Decodable {
    struct Failure: Decodable { let `class`: String; let message: String }
    let name: String
    let template: String
    let output: String?
    let error: Failure?
}

private struct Catalog: Decodable { let cases: [CatalogCase] }

func loadCatalog(_ name: String) throws -> [CatalogCase] {
    let url = try #require(Bundle.module.url(forResource: "Fixtures/\(name)", withExtension: "json"))
    return try JSONDecoder().decode(Catalog.self, from: Data(contentsOf: url)).cases
}

/// Reads a fixture value with key order taken from the source text of the case.
func liquidValue(_ json: String) throws -> LiquidValue {
    LiquidValue(try JSONSerializationOrdered.parse(json))
}

/// A minimal order-preserving JSON reader for the fixtures' `page` and `data` objects.
enum JSONSerializationOrdered {
    indirect enum Value { case null, bool(Bool), integer(Int64), number(Double), string(String), array([Value]), object([(String, Value)]) }

    static func parse(_ text: String) throws -> Value {
        var parser = Parser(bytes: Array(text.utf8))
        return try parser.value()
    }

    struct Parser {
        let bytes: [UInt8]
        var index = 0
        mutating func skip() { while index < bytes.count, [32, 9, 10, 13].contains(bytes[index]) { index += 1 } }
        mutating func value() throws -> Value {
            skip()
            switch bytes[index] {
            case UInt8(ascii: "{"):
                index += 1
                var entries: [(String, Value)] = []
                skip()
                if bytes[index] == UInt8(ascii: "}") { index += 1; return .object(entries) }
                while true {
                    skip()
                    guard case .string(let key) = try value() else { throw CocoaError(.coderReadCorrupt) }
                    skip(); index += 1
                    entries.append((key, try value()))
                    skip()
                    let separator = bytes[index]; index += 1
                    if separator == UInt8(ascii: "}") { return .object(entries) }
                }
            case UInt8(ascii: "["):
                index += 1
                var values: [Value] = []
                skip()
                if bytes[index] == UInt8(ascii: "]") { index += 1; return .array(values) }
                while true {
                    values.append(try value())
                    skip()
                    let separator = bytes[index]; index += 1
                    if separator == UInt8(ascii: "]") { return .array(values) }
                }
            case UInt8(ascii: "\""):
                let start = index
                index += 1
                while bytes[index] != UInt8(ascii: "\"") { index += bytes[index] == UInt8(ascii: "\\") ? 2 : 1 }
                index += 1
                let literal = Data(bytes[start..<index])
                return .string(try JSONDecoder().decode(String.self, from: literal))
            case UInt8(ascii: "t"): index += 4; return .bool(true)
            case UInt8(ascii: "f"): index += 5; return .bool(false)
            case UInt8(ascii: "n"): index += 4; return .null
            default:
                let start = index
                while index < bytes.count, "+-0123456789.eE".utf8.contains(bytes[index]) { index += 1 }
                let text = String(decoding: bytes[start..<index], as: UTF8.self)
                if let integer = Int64(text) { return .integer(integer) }
                return .number(Double(text)!)
            }
        }
    }
}

extension LiquidValue {
    init(_ value: JSONSerializationOrdered.Value) {
        switch value {
        case .null: self = .null
        case .bool(let flag): self = .bool(flag)
        case .integer(let integer): self = .integer(integer)
        case .number(let number): self = .number(number)
        case .string(let string): self = .string(string)
        case .array(let values): self = .array(values.map(LiquidValue.init))
        case .object(let entries): self = .object(LiquidObject(entries.map { .init($0.0, LiquidValue($0.1)) }))
        }
    }
}

/// The reference site of Tools/JekyllReference/site as a host would supply it.
enum ReferenceSite {
    static let includes: [String: String] = [
        "_includes/assign.html": "{% assign leaked = \"from include\" %}inner:{{ leaked }}",
        "_includes/greet.html": "Hello {{ include.name | default: \"nobody\" }}!",
        "_includes/nested.html": "[{% include greet.html name=include.who %}]",
        "_includes/page.html": "{{ page.title }}|{{ include.x }}",
        "_includes/params.html": "{% for p in include %}{{ p[0] }}={{ p[1] | inspect }};{% endfor %}",
        "docs/snippet.html": "snippet in docs: {{ include.word | default: \"none\" }}",
    ]

    static let firstPost: LiquidValue = .object([
        "title": "First", "date": "2026-01-02 00:00:00 +0000", "categories": [], "path": "_posts/2026-01-02-first.md",
        "url": "/2026/01/02/first.html", "slug": "first",
    ])
    static let secondPost: LiquidValue = .object([
        "title": "Second post", "date": "2026-03-04 00:00:00 +0000", "categories": ["news"],
        "path": "_posts/2026-03-04-second-post.md", "url": "/news/2026/03/04/second-post.html", "slug": "second-post",
    ])

    static let site: LiquidValue = .object([
        "url": "https://example.com", "baseurl": "/blog", "title": "Reference site",
        "posts": [secondPost, firstPost],
        "documents": [firstPost, secondPost],
        "pages": [
            .object(["title": "About", "path": "about.md", "url": "/about/"]),
            .object(["title": "Guide", "path": "docs/guide.md", "url": "/docs/guide.html"]),
        ],
        "static_files": [.object(["path": "/docs/snippet.html", "url": "/docs/snippet.html"])],
        "data": .object(["people": [
            .object(["name": "Ada", "role": "admin", "age": 36]),
            .object(["name": "Linus", "role": "dev", "age": 28]),
            .object(["name": "Grace", "role": "admin", "age": 45]),
            .object(["name": "Bob", "age": 30]),
        ]]),
    ])

    static func render(_ entry: CatalogCase, pageJSON: String?, dataJSON: String?) async throws -> String {
        let profile = try LiquidJekyll.makeProfile()
        var page: [LiquidObject.Entry] = [.init("path", "index.html"), .init("url", "/index.html")]
        if let pageJSON, case .object(let object) = try liquidValue(pageJSON) {
            for entry in object.entries {
                if let index = page.firstIndex(where: { $0.key == entry.key }) { page[index] = entry } else { page.append(entry) }
            }
        }
        var context: [LiquidObject.Entry] = [.init("site", site), .init("page", .object(LiquidObject(page)))]
        if let dataJSON, case .object(let object) = try liquidValue(dataJSON) { context += object.entries }
        let template = try LiquidTemplate(entry.template, extensionProfile: profile)
        let partials = try includes.mapValues { try LiquidTemplate($0, extensionProfile: profile) }
        return try await LiquidEngine().render(template, context: LiquidObject(context), templates: partials)
    }
}

/// Removes token spans but keeps `hll` line marks, so highlighted code compares by
/// markup, text and marked lines (ADR-0002, decision 6: no token identity with Rouge).
func strippingTokenSpans(_ html: String) -> String {
    var result = ""
    var stack: [Bool] = []
    var rest = Substring(html)
    while let open = rest.range(of: "<span") ?? nil, let close = rest.range(of: "</span>") {
        if open.lowerBound < close.lowerBound {
            result += rest[..<open.lowerBound]
            let end = rest[open.upperBound...].firstIndex(of: ">")!
            let tag = rest[open.lowerBound...end]
            let keep = tag.contains("class=\"hll\"")
            stack.append(keep)
            if keep { result += tag }
            rest = rest[rest.index(after: end)...]
        } else {
            result += rest[..<close.lowerBound]
            if stack.popLast() == true { result += "</span>" }
            rest = rest[close.upperBound...]
        }
    }
    while let close = rest.range(of: "</span>") {
        result += rest[..<close.lowerBound]
        if stack.popLast() == true { result += "</span>" }
        rest = rest[close.upperBound...]
    }
    return result + rest
}

/// Error cases whose message differs: a missing include names the template, not the
/// site directory, and the first incomparable pair depends on the sort algorithm.
let errorMessageDifferences: Set<String> = ["include/missing", "include_relative/missing", "sort/plain"]

/// Cases whose difference from Jekyll 4.4.1 is deliberate, with the reason.
let catalogExclusions: [String: String] = {
    // The template has `\"` inside a double-quoted string. Liquid 4's lax parser ends the
    // string there and drops the rest; Swift-Liquid follows Liquid 5.14 and reports an
    // unterminated string. JekyllFilterTests checks these filters with the same text.
    let liquid4Lax = "Liquid 4 lax parsing of an unterminated string (Liquid 5.14 rejects it)"
    return ["xml_escape/mixed": liquid4Lax, "cgi_escape/mixed": liquid4Lax, "uri_escape/mixed": liquid4Lax,
            "inspect/string": liquid4Lax]
}()

@Suite("Jekyll tags and filters against Jekyll 4.4.1")
struct JekyllCatalogTests {
    @Test func catalogMatchesReference() async throws {
        let jekyll = try loadCatalog("jekyll-4.4.1")
        let pages = Dictionary(uniqueKeysWithValues: try loadCatalog("github-pages-233").map { ($0.name, $0) })
        let raw = try String(contentsOf: try #require(Bundle.module.url(forResource: "Fixtures/jekyll-4.4.1", withExtension: "json")), encoding: .utf8)
        let rawCases = try rawCaseObjects(raw)
        var failures: [String] = []
        var passed = 0
        for entry in jekyll {
            // markdownify follows GitHub Pages' CommonMarkGhPages, not kramdown (decision 5).
            let reference = entry.name.hasPrefix("markdownify/") ? try #require(pages[entry.name]) : entry
            let fields = rawCases[entry.name] ?? [:]
            let actual: Result<String, Error>
            do { actual = .success(try await ReferenceSite.render(entry, pageJSON: fields["page"], dataJSON: fields["data"])) }
            catch { actual = .failure(error) }
            let ok: Bool
            switch (actual, reference.output) {
            case (.success(let output), let expected?):
                ok = expected.contains("class=\"highlight\"") || expected.contains("highlighter-rouge")
                    ? strippingTokenSpans(output) == strippingTokenSpans(expected) : output == expected
                if !ok { failures.append("\(entry.name): got \(output.debugDescription) want \(expected.debugDescription)") }
            case (.failure(let error), nil):
                // The message must carry Jekyll's, except where the site layout or Ruby's
                // sort order shows through (listed in `errorMessageDifferences`).
                let wanted = reference.error!.message.replacingOccurrences(of: "Liquid error (line 1): ", with: "")
                let prefix = String(wanted.prefix { $0 != ":" })
                ok = "\(error)".contains(prefix) || errorMessageDifferences.contains(entry.name)
                if !ok { failures.append("\(entry.name): threw \(error), want \(wanted)") }
            case (.failure(let error), _?): ok = false; failures.append("\(entry.name): threw \(error)")
            case (.success(let output), nil): ok = false; failures.append("\(entry.name): rendered \(output.debugDescription), want error \(reference.error!.message)")
            }
            if ok { passed += 1 } else if catalogExclusions[entry.name] != nil { failures.removeLast() }
        }
        #expect(jekyll.count == 172)
        #expect(failures.isEmpty, Comment(rawValue: "\(failures.count) failures:\n" + failures.joined(separator: "\n")))
        print("catalog: \(passed) of \(jekyll.count) match, \(catalogExclusions.count) excluded")
    }
}

/// The raw JSON text of each case's `page` and `data`, to keep key order.
func rawCaseObjects(_ text: String) throws -> [String: [String: String]] {
    guard case .object(let root) = try JSONSerializationOrdered.parse(text),
          case .array(let cases)? = root.first(where: { $0.0 == "cases" })?.1 else { return [:] }
    var result: [String: [String: String]] = [:]
    for item in cases {
        guard case .object(let fields) = item, case .string(let name)? = fields.first(where: { $0.0 == "name" })?.1 else { continue }
        var entry: [String: String] = [:]
        for key in ["page", "data"] {
            if let value = fields.first(where: { $0.0 == key })?.1 { entry[key] = serialize(value) }
        }
        result[name] = entry
    }
    return result
}

func serialize(_ value: JSONSerializationOrdered.Value) -> String {
    switch value {
    case .null: "null"
    case .bool(let flag): flag ? "true" : "false"
    case .integer(let integer): String(integer)
    case .number(let number): "\(number)"
    case .string(let string): String(decoding: try! JSONEncoder().encode(string), as: UTF8.self)
    case .array(let values): "[" + values.map(serialize).joined(separator: ",") + "]"
    case .object(let entries): "{" + entries.map { serialize(.string($0.0)) + ":" + serialize($0.1) }.joined(separator: ",") + "}"
    }
}
#endif
