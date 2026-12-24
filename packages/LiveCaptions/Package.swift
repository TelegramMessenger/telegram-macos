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
        .executable(name: "LiveCaptionsServiceRunner", targets: ["LiveCaptionsServiceRunner"]),
    ],
    dependencies: [
        .package(name: "BoundedInflate", path: "../BoundedInflate"),
        .package(name: "PlatformIsolation", path: "../PlatformIsolation"),
        .package(name: "PlatformMac", path: "../PlatformMac"),
        .package(name: "PlatformServices", path: "../PlatformServices"),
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
            dependencies: [.product(name: "PlatformServices", package: "PlatformServices")],
            path: "Sources/LiveCaptionsContract"),
        .target(
            name: "LiveCaptionsStreams",
            dependencies: ["LiveCaptionsContract", .product(name: "PlatformServices", package: "PlatformServices")],
            path: "Sources/LiveCaptionsStreams"),
        .target(
            name: "LiveCaptions",
            dependencies: ["LiveCaptionsContract", .product(name: "PlatformServices", package: "PlatformServices")],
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
                "LiveCaptionsContract",
                "LiveCaptionsCore",
                "LiveCaptionsStreams",
                .product(name: "IsolatedXPC", package: "PlatformMac", condition: .when(platforms: [.macOS])),
                .product(name: "IsolatedProcess", package: "PlatformIsolation", condition: .when(platforms: [.linux, .windows])),
                .product(name: "PlatformServices", package: "PlatformServices"),
            ],
            path: "Sources/LiveCaptionsServer"),
        .executableTarget(
            name: "LiveCaptionsServiceRunner",
            dependencies: ["LiveCaptionsServer"],
            path: "Sources/LiveCaptionsServiceRunner"),
        .testTarget(
            name: "LiveCaptionsStreamsTests",
            dependencies: ["LiveCaptions", "LiveCaptionsContract", "LiveCaptionsStreams", .product(name: "PlatformServices", package: "PlatformServices")],
            path: "Tests/LiveCaptionsStreamsTests"),
        .testTarget(
            name: "LiveCaptionsCoreTests",
            dependencies: ["LiveCaptions", "LiveCaptionsCore", "LiveCaptionsStreams", .product(name: "ContentDigest", package: "BoundedInflate"), .product(name: "PlatformServices", package: "PlatformServices")],
            path: "Tests/LiveCaptionsCoreTests"),
    ]
)

#if os(macOS)
let portableOnly = ProcessInfo.processInfo.environment["LOOM_PORTABLE"] == "1"
#else
let portableOnly = ProcessInfo.processInfo.environment["LOOM_PORTABLE"] == "1" || ProcessInfo.processInfo.environment["LIVE_CAPTIONS_NATIVE"] != "1"
if !portableOnly {
    package.dependencies.removeAll { $0.name == "PlatformMac" }
    for target in package.targets where target.name == "LiveCaptionsServer" {
        target.dependencies.removeAll {
            if case let .productItem(name, _, _, _) = $0 { return name == "IsolatedXPC" }
            return false
        }
    }
}
#endif

if portableOnly {
package.dependencies.removeAll { ["BoundedInflate", "PlatformIsolation", "PlatformMac"].contains($0.name) }
package.products.removeAll { $0.name != "LiveCaptions" }
package.targets.removeAll { ["TinyASR", "LiveCaptionsCore", "LiveCaptionsServer", "LiveCaptionsServiceRunner", "LiveCaptionsCoreTests"].contains($0.name) }
package.targets.append(.testTarget(
    name: "CallCaptionsEngineTests",
    dependencies: ["LiveCaptions"],
    path: "Tests/LiveCaptionsCoreTests",
    exclude: ["CaptionRecognizerTests.swift", "LiveCaptionsKnownAnswerTests.swift", "LiveCaptionsCorpusTests.swift"]))
}
