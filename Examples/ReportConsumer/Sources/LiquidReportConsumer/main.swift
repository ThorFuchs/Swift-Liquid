import Liquid

@main struct LiquidReportConsumer {
    static func main() async throws {
        let engine = LiquidEngine()
        let root = try engine.compile("A{% render 'p' %}B")
        let parsed = try engine.compile("P")
        let registry = try LiquidTemplateRegistry([.init("p", .parsed(parsed))])
        let compositions: [LiquidComposition] = [
            .parsed(["p": parsed]), .lazySources(["p": "P", "unused": "{% if %}"], resolver: nil),
            .exactRegistry(registry)
        ]
        for composition in compositions {
            for policy in [LiquidExecutionPolicy.fail, .recover] {
                for measured in [false, true] {
                    let report = try await engine.renderReport(root, options: .init(composition: composition, policy: policy, collectMetrics: measured))
                    precondition(report.output == "APB" && !report.hasErrors && (report.metrics != nil) == measured)
                }
            }
        }
        let host = LiquidHostObject("article", properties: [LiquidHostProperty("title") { "T" }])
        let hostRoot = try engine.compile("{{ article.title }}")
        for policy in [LiquidExecutionPolicy.fail, .recover] {
            let report = try await engine.renderReport(hostRoot, options: .init(hostObjects: [host], policy: policy, collectMetrics: true))
            precondition(report.output == "T" && report.metrics != nil)
        }
        let throwing = try LiquidEngine(filters: [LiquidFilter("foreign") { _, _, _ in throw LiquidError.invalidValue("callback") }])
        do { _ = try await throwing.renderReport(try throwing.compile("{{ 'x' | foreign }}")); preconditionFailure("expected callback error") }
        catch let liquidError as LiquidError where liquidError.code == .invalidValue { let message = liquidError.message; precondition(message == "callback") }
        print("Liquid report consumer passed")
    }
}
