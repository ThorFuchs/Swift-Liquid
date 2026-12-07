// SPDX-License-Identifier: Apache-2.0
import Foundation
import Liquid

struct CLIInputError: Error, CustomStringConvertible {
    let description: String
    init(_ message: String) { description = message }
}
struct PartialFile {
    let name: String
    let url: URL
}

enum CLIFileSafety {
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

    static func validate(destinations: [String], inputs: [URL]) throws {
        let urls = destinations.map { MetricsFile.canonicalURL(URL(fileURLWithPath: $0)) }
        for (i, destination) in urls.enumerated() {
            let parent = destination.deletingLastPathComponent()
            let sensitive = (try? parent.resourceValues(forKeys: [.volumeSupportsCaseSensitiveNamesKey]).volumeSupportsCaseSensitiveNames) ?? false
            for other in inputs.map(MetricsFile.canonicalURL) + Array(urls.prefix(i)) {
                let samePath = samePath(destination.path, other.path, caseSensitive: sensitive)
                if samePath || MetricsFile.sameFile(destination, other) { throw CLIError("Output destination aliases a protected file", code: "cli.usage.destination_alias") }
            }
        }
    }
}
