// SPDX-License-Identifier: Apache-2.0
import Liquid

@main
struct MetricsConsumer {
    static func checked<T: Sendable>(_ value: T) -> T { value }
    static func main() async throws {
        let engine = LiquidEngine()
        let source = "{{ name }}{% render 'part' %}"
        let partials = ["part": "{% for i in (1..2) %}!{% endfor %}"]
        let root = checked(try LiquidTemplate(source))
        let parsedPartials = try partials.mapValues { try LiquidTemplate($0) }
        let measured = checked(try await engine.renderReport(root, context: ["name": "Swift"],
            options: LiquidReportOptions(composition: .parsed(parsedPartials), collectMetrics: true)))
        precondition(measured.output == "Swift!!" && measured.diagnostics.isEmpty)
        let metrics = checked(try measured.metrics ?? { preconditionFailure("Expected metrics") }())
        precondition(metrics.parseDuration == nil && metrics.totalDuration > .zero)
        precondition(metrics.outputBytes == 7 && metrics.loopIterations == 2 && metrics.admittedValues == 1)
        let host = try LiquidEngine(filters: [LiquidFilter("fail") { _, _, _ in throw LiquidCallbackFailure("expected") }])
        let parsedFailure = try LiquidTemplate("{% assign x = '' | fail %}")
        let recovered = try await host.renderReport(parsedFailure,
            options: LiquidReportOptions(policy: .recover, collectMetrics: true))
        precondition(recovered.output.isEmpty && recovered.diagnostics.count == 1 && recovered.metrics?.admittedValues == 1)
        precondition(recovered.diagnostics.first?.code == .recoverableHost)
        print("Public metrics consumer passed.")
    }
}
