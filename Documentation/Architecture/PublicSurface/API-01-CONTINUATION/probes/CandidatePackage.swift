// swift-tools-version: 6.4
import PackageDescription
let package = Package(name:"APICompatibility",platforms:[.macOS(.v14)],dependencies:[.package(name:"Swift-Liquid",path:"$CHECKOUT")],targets:[.executableTarget(name:"Probe",dependencies:[.product(name:"Liquid",package:"Swift-Liquid")])],swiftLanguageModes:[.v6])
