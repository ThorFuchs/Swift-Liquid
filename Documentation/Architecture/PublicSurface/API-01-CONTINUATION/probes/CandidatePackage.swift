// swift-tools-version: 6.4
import PackageDescription
let package = Package(name:"APICompatibility",platforms:[.macOS(.v14)],dependencies:[.package(name:"Swift-Liquid",path:"/Users/thorfuchs/.codex/worktrees/api01-durable/Swift-Liquid")],targets:[.executableTarget(name:"Probe",dependencies:[.product(name:"Liquid",package:"Swift-Liquid")])],swiftLanguageModes:[.v6])
