// SPDX-License-Identifier: Apache-2.0
// Focused Q1-T31 witness for admitted-depth bracket access under sanitizers.
import Foundation

@main
struct Q1T31DeepAccessProbe {
    static func main() async throws {
        guard CommandLine.arguments.count == 3,
              let depth = Int(CommandLine.arguments[1]), depth > 0,
              let mode = LiquidSyntaxMode(rawValue: CommandLine.arguments[2]) else {
            fatalError("usage: probe <depth> <lax|strict|strict2>")
        }
        let source = "{{ " + String(repeating: "a[", count: depth) + "'k'" +
            String(repeating: "]", count: depth) + " }}"
        let result = try await Task.detached {
            var parser = try SPParser(source, mode: mode,
                                      limits: LiquidLimits(nestingDepth: 64))
            return try parser.parse()
        }.value
        guard case .template(let nodes) = result.template.ast,
              case .output = nodes.first else {
            fatalError("validated deep-access AST missing")
        }
        print("accepted depth=\(depth) mode=\(mode.rawValue) work=\(result.work)")
    }
}
