// SPDX-License-Identifier: Apache-2.0
// Qualification-only direct AST projection. Production parser remains unchanged.
import Foundation
@main struct SystemOrderingProbe {
    static func main() async throws {
        let d1 = try LiquidSystemDescriptor([.init("title", .text("first"))])
        let d2 = try LiquidSystemDescriptor([.init("title", .text("second"))])
        let text = try LiquidSystemPolicyIdentity(role: "content", bytes: [1], context: .htmlTextV1)
        let html = try LiquidSystemPolicyIdentity(role: "content", bytes: [2], context: .htmlFlowFragmentV1)
        let i: LiquidSystemValue = .ordinary(.integer(9_007_199_254_740_993))
        let f: LiquidSystemValue = .ordinary(.number(9_007_199_254_740_992))
        let s: LiquidSystemValue = .ordinary(.string("b"))
        func wrap(_ value: LiquidSystemValue) -> LiquidSystemValue { .decorated(.init(primary: value)) }
        let first: LiquidSystemValue = .decorated(.init(primary: i, descriptor: d1, plain: .qualified("one"), htmlText: .qualified("x", text), html: .qualified("<a>", html)))
        let second: LiquidSystemValue = .decorated(.init(primary: i, descriptor: d2, plain: .qualified("two"), htmlText: .qualified("y", text), html: .qualified("<b>", html)))
        let cases: [(String,LiquidSystemValue,LiquidSystemValue,LiquidSystemValue,LiquidSystemValue)] = [
            ("decorated-int",first,f,i,f), ("decorated-float",i,wrap(f),i,f),
            ("both-decorated",first,wrap(f),i,f), ("string",wrap(s),.ordinary(.string("a")),s,.ordinary(.string("a"))),
            ("equal-different-products",first,second,i,i),
            ("boolean",wrap(.ordinary(.bool(false))),i,.ordinary(.bool(false)),i),
            ("null",wrap(.ordinary(.null)),i,.ordinary(.null),i),
            ("array",wrap(.array([.ordinary(.integer(1))])),i,.array([.ordinary(.integer(1))]),i),
            ("object",wrap(.object([.init("k",.ordinary(.integer(1)))])),i,.object([.init("k",.ordinary(.integer(1)))]),i)
        ]
        var rows: [[String:Any]] = []
        for mode in [LiquidSyntaxMode.lax,.strict,.strict2] {
            for (id,left,right,plainLeft,plainRight) in cases {
                for op in ["<","<=",">",">="] {
                    let fragment = "{% if left \(op) right %}"
                    for frontend in ["oracle","combined"] {
                        let template: LiquidTemplate
                        if frontend == "oracle" { template = try LiquidTemplate(fragment+"T{% else %}F{% endif %}",syntaxMode:mode) }
                        else { var parser = try SPParser(fragment,mode:mode); template = try parser.conditionHarness().template }
                        func render(_ a: LiquidSystemValue, _ b: LiquidSystemValue) async throws -> (String,[String]) {
                            let renderer = Renderer(systemContextEnabled:true)
                            let av=try renderer.systemRuntime(a), bv=try renderer.systemRuntime(b)
                            let result=try await renderer.render(template.ast,with:RuntimeVariables([("left",av),("right",bv)]))
                            return (result,renderer.diagnostics.map(\.message))
                        }
                        let actual = try await render(left,right), expected = try await render(plainLeft,plainRight)
                        rows.append(["id":id,"mode":mode.rawValue,"operator":op,"frontend":frontend,
                                     "actual":actual.0,"expected":expected.0,"diagnostics":actual.1,"plainDiagnostics":expected.1])
                    }
                }
            }
        }
        print(String(decoding:try JSONSerialization.data(withJSONObject:rows,options:[.sortedKeys]),as:UTF8.self))
    }
}
