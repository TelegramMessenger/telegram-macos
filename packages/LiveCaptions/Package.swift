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
            name: "LiveCaptions",
            path: "Sources/LiveCaptions"),
        .target(
            name: "LiveCaptionsCore",
            dependencies: [
                "TinyASR",
            ],
            path: "Sources/LiveCaptionsCore"),
        .target(
            name: "LiveCaptionsServer",
            dependencies: [
                "LiveCaptions",
                "LiveCaptionsCore",
            ],
            path: "Sources/LiveCaptionsServer"),
        .testTarget(
            name: "LiveCaptionsCoreTests",
            dependencies: ["LiveCaptions", "LiveCaptionsCore", "LiveCaptionsServer"],
            path: "Tests/LiveCaptionsCoreTests"),
    ]
)
