// swift-tools-version: 6.4
// SPDX-License-Identifier: Apache-2.0
import CompilerPluginSupport
import PackageDescription

let package = Package(
    name: "Swift-Liquid",
    platforms: [.macOS(.v15), .iOS(.v18), .tvOS(.v18), .watchOS(.v11), .visionOS(.v2)],
    products: [
        .library(name: "Liquid", targets: ["Liquid"]),
        .library(name: "LiquidJekyll", targets: ["LiquidJekyll"]),
        .executable(name: "liquid", targets: ["LiquidCLI"]),
        // Typed templates (#110): `liquid check` on every template of a target at build time.
        .plugin(name: "LiquidContractCheck", targets: ["LiquidContractCheck"]),
        // Extension macros (#112): `@LiquidFilter`, `@LiquidTag` and `@LiquidExtension`,
        // which are empty without the Macros trait.
        .library(name: "LiquidMacros", targets: ["LiquidMacros"])
    ],
    traits: [
        // ADR-0002 amendment: the Jekyll profile and its Swift-GFM and Swift-Highlight
        // dependencies, off by default so a consumer of Liquid alone never resolves them.
        .trait(name: "Jekyll", description: "The LiquidJekyll profile with markdownify and highlighting."),
        // ADR-0004 amendment: the extension macros and their swift-syntax dependency, off by
        // default so a consumer without the trait never resolves or builds swift-syntax.
        .trait(name: "Macros", description: "The LiquidMacros extension macros, built with swift-syntax.")
    ],
    dependencies: [
        // ADR-0001: the only core package. 4.0.2 admitted 1.14.0..<3.0.0; 5.0 requires Swift-JSON 2 (#100).
        .package(url: "https://github.com/ThorFuchs/Swift-JSON.git", from: "2.0.0"),
        // ADR-0002: used by LiquidJekyll only, behind the Jekyll trait.
        .package(url: "https://github.com/ThorFuchs/Swift-GFM.git", from: "1.4.0"),
        .package(url: "https://github.com/ThorFuchs/Swift-Highlight.git", from: "1.16.0"),
        // ADR-0004 amendment: used by the macro plugin only, behind the Macros trait.
        .package(url: "https://github.com/swiftlang/swift-syntax.git", "602.0.0"..<"605.0.0")
    ],
    targets: [
        .target(name: "Liquid", dependencies: [
            .product(name: "JSON", package: "swift-json"),
            // Typed templates (#110, maintainer decision 2026-12-26): named-type schemas are
            // compiled, navigated and validated with Swift-JSON's JSON Schema product.
            .product(name: "JSONSchema", package: "swift-json")
        ], swiftSettings: [.enableUpcomingFeature("NonisolatedNonsendingByDefault")]),
        .executableTarget(name: "LiquidCLI", dependencies: [
            "Liquid", .product(name: "JSON", package: "swift-json")
        ], swiftSettings: [.enableUpcomingFeature("NonisolatedNonsendingByDefault")]),
        .plugin(name: "LiquidContractCheck", capability: .buildTool(), dependencies: ["LiquidCLI"]),
        .target(name: "LiquidJekyll", dependencies: [
            "Liquid",
            .product(name: "SwiftGFM", package: "swift-gfm", condition: .when(traits: ["Jekyll"])),
            .product(name: "SwiftHighlight", package: "swift-highlight", condition: .when(traits: ["Jekyll"]))
        ], swiftSettings: [.enableUpcomingFeature("NonisolatedNonsendingByDefault")]),
        .macro(name: "LiquidMacroPlugin", dependencies: [
            .product(name: "SwiftSyntaxMacros", package: "swift-syntax", condition: .when(traits: ["Macros"])),
            .product(name: "SwiftCompilerPlugin", package: "swift-syntax", condition: .when(traits: ["Macros"]))
        ]),
        .target(name: "LiquidMacros", dependencies: [
            "Liquid", .target(name: "LiquidMacroPlugin", condition: .when(traits: ["Macros"]))
        ]),
        .testTarget(name: "LiquidMacroTests", dependencies: [
            .target(name: "Liquid"), "LiquidMacros",
            .target(name: "LiquidMacroPlugin", condition: .when(traits: ["Macros"])),
            .product(name: "SwiftSyntaxMacrosGenericTestSupport", package: "swift-syntax", condition: .when(traits: ["Macros"]))
        ]),
        .testTarget(name: "LiquidJekyllTests", dependencies: ["LiquidJekyll"], resources: [.copy("Fixtures")], swiftSettings: [.enableUpcomingFeature("NonisolatedNonsendingByDefault")]),
        .testTarget(name: "LiquidTests", dependencies: ["Liquid", "LiquidCLI", .product(name: "JSON", package: "swift-json")], resources: [.copy("Fixtures")], swiftSettings: [.enableUpcomingFeature("NonisolatedNonsendingByDefault")])
    ],
    swiftLanguageModes: [.v6]
)
