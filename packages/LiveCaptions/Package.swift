// swift-tools-version:5.5
import PackageDescription
import Foundation

let root = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent()
    .deletingLastPathComponent()
    .deletingLastPathComponent()

#if os(Windows)
let library = root.appendingPathComponent("core-xprojects/tinyasr/build/windows/tinyasr.lib")
#elseif os(Linux)
let library = root.appendingPathComponent("core-xprojects/tinyasr/build/linux/libtinyasr.a")
#else
let library = root.appendingPathComponent("core-xprojects/tinyasr/build/libtinyasr.a")
#endif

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
        .package(name: "TelegramRust", path: "../TelegramRust"),
    ],
    targets: [
        .target(
            name: "TinyASR",
            path: "Sources/TinyASR",
            publicHeadersPath: "include",
            linkerSettings: [
                .unsafeFlags(["-L\(library.deletingLastPathComponent().path)"]),
                .linkedLibrary("tinyasr"),
                .linkedLibrary("ntdll", .when(platforms: [.windows])),
            ]),
        .target(
            name: "LiveCaptionsContract",
            dependencies: [.product(name: "PlatformServices", package: "PlatformServices"), .product(name: "TelegramRust", package: "TelegramRust")],
            path: "Sources/LiveCaptionsContract"),
        .target(
            name: "LiveCaptionsStreams",
            dependencies: ["LiveCaptionsContract", .product(name: "PlatformServices", package: "PlatformServices")],
            path: "Sources/LiveCaptionsStreams"),
        .target(
            name: "LiveCaptions",
            dependencies: ["LiveCaptionsContract", .product(name: "PlatformServices", package: "PlatformServices"), .product(name: "TelegramRust", package: "TelegramRust")],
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
                .product(name: "IsolatedProcess", package: "PlatformIsolation", condition: .when(platforms: [.linux, .windows, .android])),
                .product(name: "PlatformServices", package: "PlatformServices"),
            ],
            path: "Sources/LiveCaptionsServer"),
        .executableTarget(
            name: "LiveCaptionsServiceRunner",
            dependencies: ["LiveCaptionsServer"],
            path: "Sources/LiveCaptionsServiceRunner"),
        .testTarget(
            name: "LiveCaptionsStreamsTests",
            dependencies: ["LiveCaptions", "LiveCaptionsContract", "LiveCaptionsStreams", .product(name: "PlatformServices", package: "PlatformServices"), .product(name: "NamedPipeFixtures", package: "PlatformServices")],
            path: "Tests/LiveCaptionsStreamsTests"),
        .testTarget(
            name: "LiveCaptionsCoreTests",
            dependencies: [
                "LiveCaptions",
                "LiveCaptionsCore",
                .target(name: "LiveCaptionsServiceRunner", condition: .when(platforms: [.linux, .windows, .android])),
                "LiveCaptionsStreams",
                .product(name: "ContentDigest", package: "BoundedInflate"),
                .product(name: "IsolatedProcess", package: "PlatformIsolation", condition: .when(platforms: [.linux, .windows, .android])),
                .product(name: "PlatformServices", package: "PlatformServices"),
            ],
            path: "Tests/LiveCaptionsCoreTests"),
    ]
)

var portableOnly = ProcessInfo.processInfo.environment["LOOM_PORTABLE"] == "1"
#if !os(macOS)
portableOnly = portableOnly || !FileManager.default.fileExists(atPath: library.path)
package.dependencies.removeAll { $0.name == "PlatformMac" }
package.products.removeAll { $0.name == "LiveCaptionsServiceRunner" }
package.products.append(.executable(name: "LiveCaptionsService", targets: ["LiveCaptionsServiceRunner"]))
for target in package.targets {
    target.dependencies.removeAll {
        guard case let .productItem(_, package, _, _) = $0 else { return false }
        return package == "PlatformMac"
    }
}
#endif

if portableOnly {
package.dependencies.removeAll { ["BoundedInflate", "PlatformIsolation", "PlatformMac"].contains($0.name) }
package.products.removeAll { $0.name != "LiveCaptions" }
package.targets.removeAll { ["TinyASR", "LiveCaptionsCore", "LiveCaptionsServer", "LiveCaptionsServiceRunner", "LiveCaptionsCoreTests"].contains($0.name) }
package.targets.append(.testTarget(
    name: "CaptionResamplerTests",
    dependencies: ["LiveCaptions"],
    path: "Tests/LiveCaptionsCoreTests",
    exclude: ["CaptionProcessTests.swift", "CaptionRecognizerTests.swift", "LiveCaptionsKnownAnswerTests.swift", "LiveCaptionsCorpusTests.swift"]))
}
