// SPDX-License-Identifier: Apache-2.0
import Foundation
import PackagePlugin

/// Checks every `.liquid` file of a target with `liquid check` during the build.
///
/// An optional `liquid-contract.json` in the target directory supplies named
/// types, globals, the partial directory and strictness (see `liquid check --help`).
/// Errors fail the build and appear at the template line; warnings do not fail it.
/// Each template is its own build step and reruns only when a template, the
/// configuration or a schema changes.
@main
struct LiquidContractCheck: BuildToolPlugin {
    func createBuildCommands(context: PluginContext, target: Target) throws -> [Command] {
        guard let target = target as? SourceModuleTarget else { return [] }
        let liquid = try context.tool(named: "LiquidCLI").url
        let templates = liquidFiles(under: target.directoryURL)
        guard !templates.isEmpty else { return [] }

        let config = target.directoryURL.appending(path: "liquid-contract.json")
        var inputs = templates
        var arguments: [String] = []
        if FileManager.default.fileExists(atPath: config.path) {
            inputs.append(config)
            inputs += try schemaFiles(config)
            arguments += ["--contract-config", config.path]
        }
        let output = context.pluginWorkDirectoryURL
        return templates.map { template in
            let relative = template.path.hasPrefix(target.directoryURL.path)
                ? String(template.path.dropFirst(target.directoryURL.path.count).drop { $0 == "/" }) : template.lastPathComponent
            let stem = relative.map { $0.isLetter || $0.isNumber ? $0 : "_" }
            // A comment-only Swift file: a declared output SwiftPM accepts and compiles to nothing.
            let report = output.appending(path: "LiquidContract\(String(stem)).swift")
            return .buildCommand(displayName: "Checking Liquid contract of \(relative)", executable: liquid,
                                 arguments: ["check", template.path] + arguments + ["--output", report.path],
                                 inputFiles: inputs, outputFiles: [report])
        }
    }

    /// Every `.liquid` file below the target directory. A `.copy` resource is a
    /// single directory entry in the target's file list, so the plugin walks the tree.
    private func liquidFiles(under directory: URL) -> [URL] {
        guard let walk = FileManager.default.enumerator(at: directory, includingPropertiesForKeys: [.isRegularFileKey],
                                                         options: [.skipsHiddenFiles]) else { return [] }
        return walk.compactMap { $0 as? URL }.filter { $0.pathExtension == "liquid" }
            .map(\.standardizedFileURL).sorted { $0.path < $1.path }
    }

    /// The schema files a configuration names, so editing a schema reruns the check.
    private func schemaFiles(_ config: URL) throws -> [URL] {
        let data = try Data(contentsOf: config)
        guard let object = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let types = object["types"] as? [String: Any] else { return [] }
        return types.values.compactMap { $0 as? String }.map {
            URL(fileURLWithPath: $0, relativeTo: config.deletingLastPathComponent()).standardizedFileURL
        }
    }
}
