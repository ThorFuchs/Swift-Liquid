// swift-tools-version: 6.4
// SPDX-License-Identifier: Apache-2.0
import PackageDescription

// The examples of the documentation site. Scripts/build_documentation_site.py runs one
// example per invocation inside its Gallery folder and compares stdout with Expected/.
let package = Package(
    name: "LiquidSiteGallery",
    platforms: [.macOS(.v15)],
    dependencies: [.package(name: "Swift-Liquid", path: "../..")],
    targets: [.executableTarget(name: "LiquidSiteGallery", dependencies: [.product(name: "Liquid", package: "Swift-Liquid")])],
    swiftLanguageModes: [.v6]
)
