// swift-tools-version: 6.4
// SPDX-License-Identifier: Apache-2.0
import PackageDescription

let package = Package(
    name: "Swift-Liquid",
    platforms: [.macOS(.v15), .iOS(.v18), .tvOS(.v18), .watchOS(.v11), .visionOS(.v2)],
    products: [
        .library(name: "Liquid", targets: ["Liquid"]),
        .executable(name: "liquid", targets: ["LiquidCLI"])
    ],
    dependencies: [
        // ADR-0001: the only permitted package. 4.0 requires the WP0 release (decision D1);
        // 1.12.1 is the interim development baseline.
        .package(url: "https://github.com/ThorFuchs/Swift-JSON.git", from: "1.12.1")
    ],
    targets: [
        .target(name: "Liquid", dependencies: [.product(name: "JSON", package: "swift-json")]),
        .executableTarget(name: "LiquidCLI", dependencies: [
            "Liquid", .product(name: "JSON", package: "swift-json")
        ]),
        .testTarget(name: "LiquidTests", dependencies: ["Liquid", "LiquidCLI", .product(name: "JSON", package: "swift-json")], resources: [.copy("Fixtures")])
    ],
    swiftLanguageModes: [.v6]
)
