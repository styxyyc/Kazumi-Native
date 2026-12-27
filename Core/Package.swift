// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "KazumiCore",
    platforms: [.iOS("27.0"), .macOS(.v15)],
    products: [.library(name: "KazumiCore", targets: ["KazumiCore"])],
    targets: [
        .target(name: "CXPath", linkerSettings: [.linkedLibrary("xml2")]),
        .target(name: "KazumiCore", dependencies: ["CXPath"], linkerSettings: [.linkedLibrary("xml2")]),
        .testTarget(name: "KazumiCoreTests", dependencies: ["KazumiCore"])
    ],
    swiftLanguageModes: [.v6]
)
