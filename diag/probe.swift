import Foundation
import Liquid
@main struct H {
    static func main() async throws {
        let src = "{{ title | strip | host_label: '<', suffix: '>' | escape }}"
        let filter = LiquidFilter("host_label") { value, arguments, named in
            guard case .string(let text) = value, case .string(let prefix) = arguments.first, case .string(let suffix) = named["suffix"] else { throw CancellationError() }
            return .string(prefix + text + suffix)
        }
        let engine = try LiquidEngine(filters: [filter])
        let plain = LiquidEngine()
        let ctx: LiquidObject = ["title": " Swift "]
        let parsed = try LiquidTemplate(src)
        let partials: [String: LiquidTemplate] = [:]
        let clock = ContinuousClock()
        func median(_ body: () async throws -> Void) async rethrows -> Double {
            var t: [Double] = []
            for s in -10..<25 {
                let start = clock.now
                for _ in 0..<100 { try await body() }
                let d = start.duration(to: clock.now).components
                if s >= 0 { t.append((Double(d.seconds) * 1e9 + Double(d.attoseconds) / 1e9) / 100) }
            }
            t.sort(); return t[12]
        }
        let a = try await median { _ = try await engine.render(template: src, context: ctx, templates: [:]) }
        let b = try await median { _ = try await engine.render(parsed, context: ctx, templates: partials) }
        let c = try await median { _ = try LiquidTemplate(src) }
        let d = try await median { _ = try await engine.render(try LiquidTemplate(src), context: ctx, templates: partials) }
        let e = try await median { _ = try await plain.render(template: "{{ title | strip | upcase | escape }}", context: ctx, templates: [:]) }
        print(String(format: "%.0f %.0f %.0f %.0f %.0f", a, b, c, d, e))
    }
}
