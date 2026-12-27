// SPDX-License-Identifier: Apache-2.0
import Foundation

/// Supplies template source text by name, for example from a database, a bundle or
/// files the host reads itself.
///
/// The library calls a source only through ``LiquidTemplateCache``, never during a
/// render: the cache loads a root's literal partial references before rendering and
/// renders against an exact ``LiquidTemplateRegistry``. Implementations are trusted
/// application code and can be called concurrently.
public protocol LiquidTemplateSource: Sendable {
    /// Returns the source text of one template.
    /// - Parameter name: The exact requested name, such as `"home"` or `"partials/card.liquid"`.
    /// - Returns: The source text, or nil when the source has no template with this name.
    /// - Throws: Any host error; the cache passes it on unchanged and caches nothing.
    nonisolated(nonsending) func source(named name: String) async throws -> String?
}

/// A template source backed by a dictionary, for tests, previews and bundled templates.
public struct LiquidMemoryTemplateSource: LiquidTemplateSource {
    /// The templates, keyed by exact name.
    public let sources: [String: String]

    /// Creates a source from named template texts.
    /// - Parameter sources: Template source text keyed by exact name.
    public init(_ sources: [String: String]) { self.sources = sources }

    /// Returns the text stored under the exact name.
    /// - Parameter name: The exact requested name.
    /// - Returns: The stored text, or nil.
    public func source(named name: String) async throws -> String? { sources[name] }
}

/// Parses templates from a ``LiquidTemplateSource`` on first use and keeps them.
///
/// Use one cache for the lifetime of a server or editor session and share it between
/// tasks. ``template(named:)`` returns a parsed root; ``registry(for:)`` loads the
/// root's literal `render` and `include` references, and theirs, and returns an exact
/// registry for ``LiquidEngine/render(_:context:registry:syntaxMode:)`` or the
/// `.exactRegistry` composition of ``LiquidEngine/renderReport(_:context:options:)``.
/// A render therefore keeps the exact-registry guarantees: every partial is admitted
/// and prepared before any callback runs, and the source is never called mid-render.
///
/// Names follow the registry's lookup: the exact name first, then with `.liquid`
/// appended. A partial name computed at runtime (`{% include page.layout %}`) is not
/// loaded ahead; it renders only if an earlier call already cached it, and is missing
/// otherwise. Failed loads are not cached. Concurrent requests for one name share a
/// single load.
///
/// ```swift
/// let cache = LiquidTemplateCache(source: LiquidMemoryTemplateSource([
///     "home": "<h1>{{ title }}</h1>{% render 'footer' %}",
///     "footer.liquid": "<footer>{{ 'now' | date: '%Y' }}</footer>",
/// ]))
/// let home = try await cache.template(named: "home")
/// let html = try await LiquidEngine().render(home, context: ["title": "Hi"],
///                                            registry: try await cache.registry(for: home))
/// ```
public actor LiquidTemplateCache {
    /// The source the cache loads from.
    public nonisolated let source: any LiquidTemplateSource
    /// The parser mode for every loaded template.
    public nonisolated let syntaxMode: LiquidSyntaxMode
    /// The extension profile for every loaded template.
    public nonisolated let extensionProfile: LiquidExtensionProfile
    /// Source and depth limits for parsing; `sourceBytes` also bounds the cached total.
    public nonisolated let limits: LiquidLimits
    /// Limits on the number of cached templates and their names.
    public nonisolated let registryLimits: LiquidTemplateRegistry.Limits

    private var entries: [String: LiquidTemplate] = [:]
    private var order: [String] = []
    private var cachedBytes = 0
    private var loading: [String: Task<LiquidTemplate?, any Error>] = [:]

    /// Creates an empty cache.
    /// - Parameters:
    ///   - source: Where template text comes from.
    ///   - syntaxMode: Parser mode for every template. Defaults to `.lax`, like Shopify Liquid.
    ///   - extensionProfile: Extension grammar for every template. Defaults to the standard profile.
    ///   - limits: Parsing limits; the cached source total must stay within `sourceBytes`.
    ///   - registryLimits: Bounds on the number of cached templates and their name lengths.
    public init(source: some LiquidTemplateSource, syntaxMode: LiquidSyntaxMode = .lax,
                extensionProfile: LiquidExtensionProfile = .standard, limits: LiquidLimits = .default,
                registryLimits: LiquidTemplateRegistry.Limits = .default) {
        self.source = source
        self.syntaxMode = syntaxMode
        self.extensionProfile = extensionProfile
        self.limits = limits
        self.registryLimits = registryLimits
    }

    /// The names of the cached templates, in the order they were loaded.
    public var cachedNames: [String] { order }

    /// Returns a parsed template, loading and parsing it on first use.
    /// - Parameter name: The name as requested; `.liquid` is appended when the exact name is missing.
    /// - Returns: The parsed template.
    /// - Throws: ``LiquidTemplateCacheError/notFound(_:)``, a Liquid syntax or limit error,
    ///   ``LiquidTemplateCacheError/capacityExceeded(_:)``, the source's own error, or `CancellationError`.
    public func template(named name: String) async throws -> LiquidTemplate {
        guard let template = try await load(name) else { throw LiquidTemplateCacheError.notFound(name) }
        return template
    }

    /// Loads every template that `root` reaches through literal partial names and
    /// returns them as an exact registry.
    /// - Parameter root: A parsed root, usually from ``template(named:)``.
    /// - Returns: A registry with every cached template, in load order. Names the source
    ///   does not have stay missing and fail the render the usual way.
    /// - Throws: A Liquid syntax or limit error of a loaded partial,
    ///   ``LiquidTemplateCacheError/capacityExceeded(_:)``, the source's own error, or `CancellationError`.
    public func registry(for root: LiquidTemplate) async throws -> LiquidTemplateRegistry {
        var attempted: Set<String> = []
        while true {
            try Task.checkCancellation()
            let registry = try currentRegistry()
            let graph = try LiquidEngine(limits: limits).inspectDependencies(root, registry: registry, syntaxMode: syntaxMode)
            let missing = graph.missingReferences.map(\.requestedName).filter { attempted.insert($0).inserted }
            if missing.isEmpty { return registry }
            for name in missing { _ = try await load(name) }
        }
    }

    /// Drops one cached template, for example after its source changed.
    /// - Parameter name: The stored name, or the requested name without `.liquid`.
    public func invalidate(named name: String) {
        for candidate in [name, name + ".liquid"] where entries.removeValue(forKey: candidate) != nil {
            order.removeAll { $0 == candidate }
        }
        cachedBytes = entries.values.reduce(0) { $0 + $1.source.utf8.count }
    }

    /// Drops every cached template.
    public func invalidateAll() {
        entries.removeAll()
        order.removeAll()
        cachedBytes = 0
    }

    private func currentRegistry() throws -> LiquidTemplateRegistry {
        do {
            return try LiquidTemplateRegistry(order.map { .init($0, .parsed(entries[$0]!)) }, limits: registryLimits)
        } catch is LiquidTemplateRegistry.AdmissionError {
            throw LiquidTemplateCacheError.capacityExceeded("registryLimits")
        }
    }

    /// Loads the exact name, then the `.liquid` spelling; nil when the source has neither.
    private func load(_ name: String) async throws -> LiquidTemplate? {
        for candidate in [name, name + ".liquid"] {
            if let template = entries[candidate] { return template }
        }
        for candidate in [name, name + ".liquid"] {
            if let template = try await loadExact(candidate) { return template }
        }
        return nil
    }

    private func loadExact(_ name: String) async throws -> LiquidTemplate? {
        if let template = entries[name] { return template }
        if let pending = loading[name] { return try await pending.value }
        guard name.utf8.count <= registryLimits.nameUTF8Bytes else {
            throw LiquidTemplateCacheError.capacityExceeded("nameUTF8Bytes")
        }
        let source = self.source, syntaxMode = self.syntaxMode, profile = extensionProfile, limits = self.limits
        let task = Task<LiquidTemplate?, any Error> {
            guard let text = try await source.source(named: name) else { return nil }
            return try LiquidTemplate(text, syntaxMode: syntaxMode, extensionProfile: profile, limits: limits)
        }
        loading[name] = task
        defer { loading[name] = nil }
        guard let template = try await task.value else { return nil }
        if let raced = entries[name] { return raced }
        let bytes = template.source.utf8.count
        guard entries.count < registryLimits.entryCount else {
            throw LiquidTemplateCacheError.capacityExceeded("entryCount")
        }
        guard bytes <= limits.sourceBytes - cachedBytes else {
            throw LiquidTemplateCacheError.capacityExceeded("sourceBytes")
        }
        entries[name] = template
        order.append(name)
        cachedBytes += bytes
        return template
    }
}

/// Failures of ``LiquidTemplateCache`` that are not Liquid syntax or source errors.
public enum LiquidTemplateCacheError: Error, Sendable, Equatable {
    /// The source has no template with this name, with or without `.liquid`.
    case notFound(String)
    /// Caching another template would exceed the named limit.
    case capacityExceeded(String)
}

#if !os(WASI)

/// A template source that reads `.liquid` files below one directory.
///
/// This is the library's only file access, and it happens only when a host creates
/// this source and hands it to a ``LiquidTemplateCache``; templates themselves never
/// reach the file system. A template's name is its path relative to the directory,
/// with `/` as separator and the `.liquid` suffix kept: `partials/card.liquid`, which a
/// template can request as `'partials/card'`.
///
/// Rules: only regular files ending in `.liquid`; names with empty, `.` or `..`
/// components, hidden components (starting with `.`), backslashes or NUL are rejected;
/// symbolic links are not followed, neither for the file nor for any directory between
/// it and the root; files larger than `maximumFileBytes` and invalid UTF-8 are errors.
/// Not available on WASI.
public struct LiquidDirectorySource: LiquidTemplateSource {
    /// The directory, standardized.
    public let directory: URL
    /// The largest file the source reads, in bytes.
    public let maximumFileBytes: Int

    /// Creates a source for an existing directory.
    /// - Parameters:
    ///   - directory: The template directory.
    ///   - maximumFileBytes: The largest file to read. Defaults to 1 MiB.
    /// - Throws: ``LiquidTemplateSourceError/unreadableDirectory(_:)`` when the path is not a directory.
    public init(directory: String, maximumFileBytes: Int = 1 << 20) throws {
        let root = URL(fileURLWithPath: directory, isDirectory: true).standardizedFileURL
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: root.path, isDirectory: &isDirectory), isDirectory.boolValue,
              root.resolvingSymlinksInPath().path == root.path else {
            throw LiquidTemplateSourceError.unreadableDirectory(directory)
        }
        self.directory = root
        self.maximumFileBytes = maximumFileBytes
    }

    /// Reads one template file.
    /// - Parameter name: A relative path such as `home.liquid` or `partials/card.liquid`.
    /// - Returns: The file's text, or nil when no such regular `.liquid` file exists or the name is not admissible.
    /// - Throws: ``LiquidTemplateSourceError`` for oversized files and invalid UTF-8, or a file system error.
    public func source(named name: String) async throws -> String? {
        try Task.checkCancellation()
        guard name.hasSuffix(".liquid"), Self.admissible(name) else { return nil }
        let url = directory.appendingPathComponent(name, isDirectory: false)
        guard url.standardizedFileURL.path == url.resolvingSymlinksInPath().path,
              url.path.hasPrefix(directory.path + "/") else { return nil }
        let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
        guard let values, values.isRegularFile == true, values.isSymbolicLink != true else { return nil }
        guard (values.fileSize ?? 0) <= maximumFileBytes else { throw LiquidTemplateSourceError.fileTooLarge(name) }
        let data = try Data(contentsOf: url)
        guard data.count <= maximumFileBytes else { throw LiquidTemplateSourceError.fileTooLarge(name) }
        guard let text = String(validating: data, as: UTF8.self) else { throw LiquidTemplateSourceError.invalidUTF8(name) }
        return text
    }

    /// Lists every admissible template name below the directory, in UTF-8 byte order.
    ///
    /// Use it to load all templates at startup, for example to report syntax errors
    /// before the first request.
    /// - Parameter limit: The most names to return before failing. Defaults to 4,096, the registry's default entry count.
    /// - Returns: Relative names with the `.liquid` suffix.
    /// - Throws: ``LiquidTemplateSourceError`` when the directory cannot be listed or holds more names than `limit`.
    public func templateNames(limit: Int = 4_096) throws -> [String] {
        let keys: [URLResourceKey] = [.isRegularFileKey, .isSymbolicLinkKey]
        guard let walker = FileManager.default.enumerator(at: directory, includingPropertiesForKeys: keys,
                                                          options: [.skipsHiddenFiles]) else {
            throw LiquidTemplateSourceError.unreadableDirectory(directory.path)
        }
        let prefix = directory.path + "/"
        var names: [String] = []
        while let url = walker.nextObject() as? URL {
            try Task.checkCancellation()
            guard url.pathExtension == "liquid",
                  let values = try? url.resourceValues(forKeys: Set(keys)),
                  values.isRegularFile == true, values.isSymbolicLink != true else { continue }
            let path = url.standardizedFileURL.path
            guard path.hasPrefix(prefix) else { continue }
            let name = String(path.dropFirst(prefix.count))
            guard Self.admissible(name) else { continue }
            names.append(name)
            guard names.count <= limit else { throw LiquidTemplateSourceError.tooManyTemplates(limit) }
        }
        return names.sorted { $0.utf8.lexicographicallyPrecedes($1.utf8) }
    }

    private static func admissible(_ name: String) -> Bool {
        guard !name.isEmpty, !name.hasPrefix("/"), !name.contains("\\"), !name.contains("\u{0}") else { return false }
        return name.split(separator: "/", omittingEmptySubsequences: false).allSatisfy { component in
            !component.isEmpty && component != "." && component != ".." && !component.hasPrefix(".")
        }
    }
}

/// Failures of ``LiquidDirectorySource``.
public enum LiquidTemplateSourceError: Error, Sendable, Equatable {
    /// The path is missing, not a directory, a symbolic link, or cannot be listed.
    case unreadableDirectory(String)
    /// The named file is larger than the source's `maximumFileBytes`.
    case fileTooLarge(String)
    /// The named file is not valid UTF-8.
    case invalidUTF8(String)
    /// The directory holds more templates than the requested limit.
    case tooManyTemplates(Int)
}
#endif
