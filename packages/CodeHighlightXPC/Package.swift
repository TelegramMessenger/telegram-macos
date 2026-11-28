// swift-tools-version:5.5
import PackageDescription
import Foundation

let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

let package = Package(
    name: "CodeHighlightXPC",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "CodeHighlightXPC", targets: ["CodeHighlightXPC"]),
        .library(name: "CodeHighlightServer", targets: ["CodeHighlightServer"]),
        .executable(name: "CodeHighlightBenchmark", targets: ["CodeHighlightBenchmark"]),
    ],
    targets: [
        .target(name: "CodeHighlightXPC", linkerSettings: [.linkedFramework("IOSurface")]),
        .target(name: "CodeHighlightNative", cxxSettings: [
            .unsafeFlags(["-I" + root.appendingPathComponent("submodules/regex/include").path]),
        ]),
        .target(name: "CodeHighlightBootstrap"),
        .target(name: "CodeHighlightServer", dependencies: ["CodeHighlightXPC", "CodeHighlightNative", "CodeHighlightBootstrap"], linkerSettings: [.linkedFramework("Security")]),
        .executableTarget(name: "CodeHighlightBenchmark", dependencies: ["CodeHighlightXPC", "CodeHighlightServer"]),
        .testTarget(name: "CodeHighlightXPCTests", dependencies: ["CodeHighlightXPC", "CodeHighlightServer"]),
    ],
    cxxLanguageStandard: .cxx20
)
