// SPDX-License-Identifier: Apache-2.0
import Foundation
import Liquid
#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#elseif canImport(WASILibc)
import WASILibc
#endif

struct CLIInputError: Error, CustomStringConvertible {
    let description: String
    init(_ message: String) { description = message }
}
struct PartialFile {
    let name: String
    let url: URL
}

enum CLIFileSafety {
    /// Writes a CLI output document. Atomic (temporary file plus rename) where the
    /// platform supports it; WASI has no temporary files, so there the bytes are
    /// written in place after `validate(destinations:inputs:)` has admitted the path.
    static func write(_ data: Data, to url: URL) throws {
        #if os(WASI)
        try data.write(to: url)
        #else
        try data.write(to: url, options: .atomic)
        #endif
    }

    /// Enumerate first so all protected file identities are known before reading or evaluating.
    static func discover(_ path: String?, dependencies: Bool) throws -> [PartialFile] {
        guard let path else { return [] }
        let root = URL(fileURLWithPath: path, isDirectory: true).standardizedFileURL.resolvingSymlinksInPath()
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: root.path, isDirectory: &isDirectory), isDirectory.boolValue else { throw CLIInputError("Partial directory does not exist") }
        let keys: Set<URLResourceKey> = [.isRegularFileKey, .isSymbolicLinkKey]
        var failure: Error?
        guard let enumerator = FileManager.default.enumerator(at: root, includingPropertiesForKeys: Array(keys), options: [.skipsHiddenFiles], errorHandler: { _, e in failure = e; return false }) else { throw CLIInputError("Cannot enumerate partial directory") }
        var result: [PartialFile] = []
        var names: Set<String> = []
        var namesRemaining = LiquidDependencyLimits.default.nameBytes
        for case let url as URL in enumerator {
            try Task.checkCancellation()
            let values = try url.resourceValues(forKeys: keys)
            if values.isSymbolicLink == true { enumerator.skipDescendants(); continue }
            guard values.isRegularFile == true, url.pathExtension == "liquid" else { continue }
            let normalized = url.standardizedFileURL.resolvingSymlinksInPath()
            guard normalized.pathComponents.starts(with: root.pathComponents) else { throw CLIInputError("Partial path escapes its directory") }
            let relative = normalized.pathComponents.dropFirst(root.pathComponents.count).joined(separator: "/")
            let name = String(relative.dropLast(".liquid".count))
            if dependencies {
                guard names.insert(name).inserted else { throw CLIInputError("Ambiguous partial keys under Swift String equality") }
                guard result.count < LiquidDependencyLimits.default.templates - 1 else { throw LiquidError.limitExceeded("dependencyTemplates") }
                guard name.utf8.count <= namesRemaining else { throw LiquidError.limitExceeded("dependencyNameBytes") }
                namesRemaining -= name.utf8.count
            }
            result.append(.init(name: name, url: normalized))
        }
        if let failure { throw failure }
        return result
    }

    static func samePath(_ first: String, _ second: String, caseSensitive: Bool) -> Bool {
        if caseSensitive { return first.utf8.elementsEqual(second.utf8) }
        return first.compare(second, options: [.caseInsensitive]) == .orderedSame
    }

    /// Both URLs have already been canonicalized. Missing volume metadata is
    /// not proof of case insensitivity; inspect only ambiguous path pairs.
    static func aliases(_ first: URL, _ second: URL, caseSensitive: Bool?) -> Bool {
        if samePath(first.path, second.path, caseSensitive: true) || MetricsFile.sameFile(first, second) {
            return true
        }
        guard caseSensitive != true, samePath(first.path, second.path, caseSensitive: false) else { return false }
        if caseSensitive == false { return true }
        // When the volume property is unavailable, existing directory entries
        // can distinguish these names without creating a probe file. Two absent
        // entries or an inconclusive lookup must remain conservatively aliased.
        switch (entry(first), entry(second)) {
        case (.present(let lhs), .present(let rhs)):
            return lhs.st_dev == rhs.st_dev && lhs.st_ino == rhs.st_ino
        case (.present, .missing), (.missing, .present):
            return false
        default:
            return true
        }
    }

    private enum Entry {
        case present(stat)
        case missing
        case unknown
    }

    private static func entry(_ url: URL) -> Entry {
        guard !url.path.utf8.contains(0) else { return .unknown }
        var info = stat()
        let result = url.path.withCString { lstat($0, &info) }
        if result == 0 {
            // An unresolved symlink is not evidence that the referents differ.
            guard (info.st_mode & mode_t(S_IFMT)) != mode_t(S_IFLNK) else { return .unknown }
            return .present(info)
        }
        return errno == ENOENT ? .missing : .unknown
    }

    static func validate(destinations: [String], inputs: [URL]) throws {
        let urls = destinations.map { MetricsFile.canonicalURL(URL(fileURLWithPath: $0)) }
        for (i, destination) in urls.enumerated() {
            let parent = destination.deletingLastPathComponent()
            let sensitive = try? parent.resourceValues(forKeys: [.volumeSupportsCaseSensitiveNamesKey]).volumeSupportsCaseSensitiveNames
            for other in inputs.map(MetricsFile.canonicalURL) + Array(urls.prefix(i)) {
                if aliases(destination, other, caseSensitive: sensitive) { throw CLIError("Output destination aliases a protected file", code: "cli.usage.destination_alias") }
            }
        }
    }
}
