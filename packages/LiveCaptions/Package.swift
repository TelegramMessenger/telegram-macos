// swift-tools-version:5.5
import PackageDescription
import Foundation

let root = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent()
    .deletingLastPathComponent()
    .deletingLastPathComponent()

let library = root.appendingPathComponent("core-xprojects/tinyasr/build").path

let package = Package(
    name: "LiveCaptions",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "LiveCaptions", targets: ["LiveCaptions"]),
        .library(name: "LiveCaptionsCore", targets: ["LiveCaptionsCore"]),
        .library(name: "LiveCaptionsServer", targets: ["LiveCaptionsServer"]),
    ],
    dependencies: [
        .package(name: "PlatformMac", path: "../PlatformMac"),
    ],
    targets: [
        .target(
            name: "TinyASR",
            path: "Sources/TinyASR",
            publicHeadersPath: "include",
            linkerSettings: [
                .unsafeFlags(["-L\(library)"]),
                .linkedLibrary("tinyasr"),
            ]),
        .target(
            name: "LiveCaptionsContract",
            path: "Sources/LiveCaptionsContract"),
        .target(
            name: "LiveCaptionsStreams",
            dependencies: ["LiveCaptionsContract"],
            path: "Sources/LiveCaptionsStreams"),
        .target(
            name: "LiveCaptions",
            dependencies: ["LiveCaptionsContract"],
            path: "Sources/LiveCaptions"),
        .target(
            name: "LiveCaptionsCore",
            dependencies: [
                "LiveCaptionsStreams",
                "TinyASR",
            ],
            path: "Sources/LiveCaptionsCore"),
        .target(
            name: "LiveCaptionsServer",
            dependencies: [
                "LiveCaptions",
                "LiveCaptionsCore",
                "LiveCaptionsStreams",
                .product(name: "ServiceSandbox", package: "PlatformMac"),
            ],
            path: "Sources/LiveCaptionsServer"),
        .testTarget(
            name: "LiveCaptionsStreamsTests",
            dependencies: ["LiveCaptionsContract", "LiveCaptionsStreams"],
            path: "Tests/LiveCaptionsStreamsTests"),
        .testTarget(
            name: "LiveCaptionsCoreTests",
            dependencies: ["LiveCaptions", "LiveCaptionsCore", "LiveCaptionsServer", "LiveCaptionsStreams"],
            path: "Tests/LiveCaptionsCoreTests"),
    ]
)

#if !os(macOS)
package.dependencies.removeAll()
package.products.removeAll { $0.name != "LiveCaptions" }
package.targets.removeAll { ["TinyASR", "LiveCaptionsCore", "LiveCaptionsServer", "LiveCaptionsCoreTests"].contains($0.name) }
package.targets.first { $0.name == "LiveCaptions" }?.exclude = ["LiveCaptionsClient.swift", "LiveCaptionsXPCProtocols.swift"]
package.targets.append(.testTarget(
    name: "CallCaptionsEngineTests",
    dependencies: ["LiveCaptions"],
    path: "Tests/LiveCaptionsCoreTests",
    exclude: ["CaptionRecognizerTests.swift", "LiveCaptionsKnownAnswerTests.swift", "LiveCaptionsXPCTests.swift"]))
#endif
