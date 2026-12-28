// SPDX-License-Identifier: Apache-2.0
import Foundation
@_spi(LiquidTools) import Liquid
import Testing

@Suite("Template sources and the template cache")
struct TemplateCacheTests {
    /// Counts how often each name is requested, to check caching and shared loads.
    actor CountingSource: LiquidTemplateSource {
        let sources: [String: String]
        var requests: [String: Int] = [:]
        var delay: Duration = .zero
        init(_ sources: [String: String], delay: Duration = .zero) { self.sources = sources; self.delay = delay }
        func source(named name: String) async throws -> String? {
            requests[name, default: 0] += 1
            if delay > .zero { try await Task.sleep(for: delay) }
            return sources[name]
        }
        func count(_ name: String) -> Int { requests[name] ?? 0 }
    }

    struct FailingSource: LiquidTemplateSource {
        struct Offline: Error {}
        func source(named name: String) async throws -> String? { throw Offline() }
    }

    @Test("Loads a root and its literal partials once, with the .liquid fallback")
    func loadsLiteralClosureOnce() async throws {
        let source = CountingSource([
            "home": "<h1>{{ title }}</h1>{% render 'card', title: title %}{% include 'footer' %}",
            "card.liquid": "[{{ title }}]{% render 'badge' %}",
            "badge": "*",
            "footer.liquid": "<footer/>",
            "unused": "never loaded",
        ])
        let cache = LiquidTemplateCache(source: source)
        let engine = LiquidEngine()
        let home = try await cache.template(named: "home")
        let registry = try await cache.registry(for: home)
        #expect(try await engine.render(home, context: ["title": "Hi"], registry: registry)
            == "<h1>Hi</h1>[Hi]*<footer/>")
        // Breadth first: the root, its references, then theirs.
        let names = await cache.cachedNames
        #expect(names == ["home", "card.liquid", "footer.liquid", "badge"])

        // A second render reuses every parsed template.
        let again = try await cache.registry(for: try await cache.template(named: "home"))
        #expect(again.count == 4)
        #expect(await source.count("home") == 1)
        #expect(await source.count("card.liquid") == 1)
        #expect(await source.count("unused") == 0)
    }

    @Test("Missing partials stay missing and fail the render the usual way")
    func missingPartial() async throws {
        let cache = LiquidTemplateCache(source: LiquidMemoryTemplateSource(["page": "a{% render 'gone' %}b"]))
        let page = try await cache.template(named: "page")
        let registry = try await cache.registry(for: page)
        #expect(registry.count == 1)
        await #expect(throws: (any Error).self) { try await LiquidEngine().render(page, registry: registry) }
        await #expect(throws: LiquidTemplateCacheError.notFound("nope")) { try await cache.template(named: "nope") }
    }

    @Test("Concurrent requests for one name share a single load")
    func sharedLoad() async throws {
        let source = CountingSource(["slow": "{{ 1 }}"], delay: .milliseconds(50))
        let cache = LiquidTemplateCache(source: source)
        async let first = cache.template(named: "slow")
        async let second = cache.template(named: "slow")
        async let third = cache.template(named: "slow")
        let templates = try await [first, second, third]
        #expect(templates.map(\.source) == ["{{ 1 }}", "{{ 1 }}", "{{ 1 }}"])
        #expect(await source.count("slow") == 1)
    }

    @Test("Syntax errors and source errors are not cached; invalidation reloads")
    func errorsAndInvalidation() async throws {
        let broken = LiquidTemplateCache(source: LiquidMemoryTemplateSource(["bad": "{% if %}"]))
        await #expect(throws: (any Error).self) { try await broken.template(named: "bad") }
        #expect(await broken.cachedNames.isEmpty)

        let offline = LiquidTemplateCache(source: FailingSource())
        await #expect(throws: FailingSource.Offline.self) { try await offline.template(named: "x") }

        let source = CountingSource(["a": "A"])
        let cache = LiquidTemplateCache(source: source)
        _ = try await cache.template(named: "a")
        await cache.invalidate(named: "a")
        #expect(await cache.cachedNames.isEmpty)
        _ = try await cache.template(named: "a")
        #expect(await source.count("a") == 2)
        await cache.invalidateAll()
        #expect(await cache.cachedNames.isEmpty)
    }

    @Test("Capacities bound the cache, and the profile applies to every template")
    func capacitiesAndProfile() async throws {
        let small = LiquidTemplateCache(source: LiquidMemoryTemplateSource(["a": "1", "b": "2"]),
                                        registryLimits: .init(entryCount: 1))
        _ = try await small.template(named: "a")
        await #expect(throws: LiquidTemplateCacheError.capacityExceeded("entryCount")) {
            try await small.template(named: "b")
        }
        let tight = LiquidTemplateCache(source: LiquidMemoryTemplateSource(["big": "123456"]),
                                        limits: LiquidLimits(sourceBytes: 4))
        await #expect(throws: (any Error).self) { try await tight.template(named: "big") }

        let shout = LiquidFilter("shout") { value, _, _ in .string((value.stringValue ?? "").uppercased()) }
        let profile = try LiquidExtensionProfile(name: "shouting", filters: [shout])
        let cache = LiquidTemplateCache(source: LiquidMemoryTemplateSource([
            "root": "{% render 'leaf' %}", "leaf": "{{ 'hi' | shout }}",
        ]), extensionProfile: profile)
        let root = try await cache.template(named: "root")
        #expect(root.extensionProfile == profile)
        #expect(try await LiquidEngine().render(root, registry: try await cache.registry(for: root)) == "HI")
    }
}

@Suite("Opt-in directory template source")
struct DirectorySourceTests {
    #if !os(WASI)
    private func makeDirectory() throws -> URL {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("liquid-dir-\(UUID().uuidString)")
        let files = [
            "home.liquid": "<h1>{{ title }}</h1>{% render 'partials/card' %}",
            "partials/card.liquid": "[card]",
            "notes.txt": "not a template",
            ".hidden/secret.liquid": "hidden",
            "partials/.draft.liquid": "draft",
        ]
        for (name, text) in files {
            let url = root.appendingPathComponent(name)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(text.utf8).write(to: url)
        }
        try Data([0xFF, 0xFE]).write(to: root.appendingPathComponent("broken.liquid"))
        try FileManager.default.createSymbolicLink(at: root.appendingPathComponent("link.liquid"),
                                                   withDestinationURL: root.appendingPathComponent("home.liquid"))
        try FileManager.default.createSymbolicLink(at: root.appendingPathComponent("linked"),
                                                   withDestinationURL: root.appendingPathComponent("partials"))
        return root
    }

    #endif

    // LiquidDirectorySource is not available on WASI; the tests keep their names there.
    @Test("Renders from files through the cache, with the adapters' naming rules")
    func rendersFromFiles() async throws {
        #if !os(WASI)
        let root = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let source = try LiquidDirectorySource(directory: root.path)
        #expect(try source.templateNames() == ["broken.liquid", "home.liquid", "partials/card.liquid"])
        let cache = LiquidTemplateCache(source: source)
        let home = try await cache.template(named: "home")
        #expect(try await LiquidEngine().render(home, context: ["title": "Hi"], registry: try await cache.registry(for: home))
            == "<h1>Hi</h1>[card]")
        #endif
    }

    @Test("Rejects traversal, hidden names, symbolic links, invalid UTF-8 and oversized files")
    func rejectsUnsafeNames() async throws {
        #if !os(WASI)
        let root = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let source = try LiquidDirectorySource(directory: root.path, maximumFileBytes: 64)
        for name in ["../home.liquid", "/etc/passwd.liquid", "partials/../home.liquid", ".hidden/secret.liquid",
                     "partials/.draft.liquid", "link.liquid", "linked/card.liquid", "notes.txt", "home", "a\\b.liquid"] {
            #expect(try await source.source(named: name) == nil, "\(name)")
        }
        await #expect(throws: LiquidTemplateSourceError.invalidUTF8("broken.liquid")) {
            try await source.source(named: "broken.liquid")
        }
        let tiny = try LiquidDirectorySource(directory: root.path, maximumFileBytes: 4)
        await #expect(throws: LiquidTemplateSourceError.fileTooLarge("home.liquid")) {
            try await tiny.source(named: "home.liquid")
        }
        #expect(throws: LiquidTemplateSourceError.unreadableDirectory("/no/such/dir")) {
            try LiquidDirectorySource(directory: "/no/such/dir")
        }
        #expect(throws: LiquidTemplateSourceError.tooManyTemplates(2)) { try source.templateNames(limit: 2) }
        #endif
    }
}
