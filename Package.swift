// swift-tools-version: 6.0
import Foundation
import PackageDescription

// SwiftBuild in the standalone Swift 6.4 Command Line Tools does not discover
// the out-of-tree Swift Testing macros when compiling a test target.
let commandLineTools = ProcessInfo.processInfo.environment["DEVELOPER_DIR"]
    ?? "/Library/Developer/CommandLineTools"
let testingPlugin = commandLineTools + "/usr/lib/swift/host/plugins/testing/libTestingMacros.dylib"
let testSettings: [SwiftSetting] = FileManager.default.fileExists(atPath: testingPlugin)
    ? [.unsafeFlags(["-load-plugin-library", testingPlugin])]
    : []

let package = Package(
    name: "PinePoints",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "PineCore", targets: ["PineCore"]),
        .executable(name: "PinePoints", targets: ["PinePoints"]),
    ],
    targets: [
        .target(name: "PineCore"),
        .executableTarget(name: "PinePoints", dependencies: ["PineCore"]),
        .testTarget(name: "PineCoreTests", dependencies: ["PineCore"], swiftSettings: testSettings),
    ]
)
