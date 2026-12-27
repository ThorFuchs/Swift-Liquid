// SPDX-License-Identifier: Apache-2.0
//
// The compiler plugin behind the `LiquidMacros` module (#112). It only exists with the
// `Macros` package trait; without the trait this target is an empty executable that no
// product depends on, so swift-syntax is neither resolved nor built.
#if Macros
import SwiftCompilerPlugin
import SwiftSyntaxMacros

@main
struct LiquidMacroPlugin: CompilerPlugin {
    let providingMacros: [any Macro.Type] = [
        LiquidFilterMacro.self,
        LiquidTagMacro.self,
        LiquidExtensionMacro.self,
    ]
}
#else
@main
enum LiquidMacroPluginDisabled {
    static func main() {}
}
#endif
