// swift-tools-version: 6.4
import PackageDescription
let package = Package(name: "APIJourneys", platforms: [.macOS(.v14)], dependencies: [.package(path: "$CHECKOUT")], targets: [.executableTarget(name: "Journeys", dependencies: [.product(name: "Liquid", package: "Swift-Liquid")])], swiftLanguageModes: [.v6])
