// swift-tools-version: 6.2
import PackageDescription
import Foundation

// Explicit local preparation only. Loading a package never downloads executable code.
let framework = ".builds/KazumiECH.xcframework"
let prepared = FileManager.default.fileExists(
    atPath: URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent(framework).path)
let optionalTargets: [Target] = prepared ? [.binaryTarget(name: "KazumiECH", path: framework)] : []
let transport: [Target.Dependency] = prepared ? ["KazumiECH"] : []
let libraries: [LinkerSetting] = prepared ? [
    .linkedLibrary("c++"), .linkedFramework("Security"), .linkedFramework("SystemConfiguration"),
    .linkedFramework("CoreFoundation"), .linkedFramework("CoreServices", .when(platforms: [.macOS])),
] : []

let package = Package(
    name: "KazumiCore",
    platforms: [.iOS("27.0"), .macOS(.v15)],
    products: [.library(name: "KazumiCore", targets: ["KazumiCore"])],
    targets: optionalTargets + [
        .target(name: "CXPath", linkerSettings: [.linkedLibrary("xml2")]),
        .target(name: "KazumiCore", dependencies: ["CXPath"] + transport, linkerSettings: [.linkedLibrary("xml2")] + libraries),
        .testTarget(name: "KazumiCoreTests", dependencies: ["KazumiCore"])
    ],
    swiftLanguageModes: [.v6]
)
