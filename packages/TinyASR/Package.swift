// swift-tools-version:5.5

import PackageDescription
import Foundation

let root = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent()
    .deletingLastPathComponent()
    .deletingLastPathComponent()

let library = root.appendingPathComponent("core-xprojects/tinyasr/build").path

let package = Package(
    name: "TinyASR",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "TinyASR", targets: ["TinyASR"]),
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
    ]
)
