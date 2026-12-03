// swift-tools-version:5.5
import PackageDescription

let package = Package(
    name: "LiveCaptions",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "LiveCaptions", targets: ["LiveCaptions"]),
        .library(name: "LiveCaptionsCore", targets: ["LiveCaptionsCore"]),
        .library(name: "LiveCaptionsServer", targets: ["LiveCaptionsServer"]),
    ],
    dependencies: [
        .package(name: "TinyASR", path: "../TinyASR"),
    ],
    targets: [
        .target(
            name: "LiveCaptions",
            path: "Sources/LiveCaptions"),
        .target(
            name: "LiveCaptionsCore",
            dependencies: [
                "LiveCaptions",
                .product(name: "TinyASR", package: "TinyASR"),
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
