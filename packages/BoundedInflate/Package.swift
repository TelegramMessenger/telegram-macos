// swift-tools-version:5.5
import Foundation
import PackageDescription

#if os(macOS)
let portableOnly = ProcessInfo.processInfo.environment["LOOM_PORTABLE"] == "1" && (ProcessInfo.processInfo.environment["TELEGRAM_ENGINE"] ?? "").isEmpty
#else
let portableOnly = true
#endif

let memorySettings: [SwiftSetting] = portableOnly ? [] : [.define("BOUNDED_MEMORY_NATIVE", .when(platforms: [.macOS]))]

let package = Package(
    name: "BoundedInflate",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "BoundedInflate", targets: ["BoundedInflate"]),
        .library(name: "BoundedInflateNative", targets: ["BoundedInflateNative"]),
        .library(name: "BoundedMemory", targets: ["BoundedMemory"]),
        .library(name: "ContentDigest", targets: ["ContentDigest"]),
        .library(name: "PictureCompression", targets: ["PictureCompression"]),
        .library(name: "UpdateDelta", targets: ["UpdateDelta"]),
        .library(name: "WalletBackupEnvelopes", targets: ["WalletBackupEnvelopes"]),
        .library(name: "ZipArchive", targets: ["ZipArchive"]),
    ],
    dependencies: [
        .package(name: "TelegramRust", path: "../TelegramRust"),
    ],
    targets: [
        .target(name: "BoundedInflate", dependencies: [.product(name: "TelegramRust", package: "TelegramRust")]),
        .target(name: "BoundedInflateNative", dependencies: [
            .target(name: "Zlib", condition: .when(platforms: [.linux, .android])),
            .target(name: "BoundedInflate", condition: .when(platforms: [.windows])),
        ]),
        .target(name: "BoundedMemoryNative", linkerSettings: [.linkedFramework("Foundation"), .linkedFramework("CoreGraphics"), .linkedFramework("CoreVideo"), .linkedFramework("IOSurface")]),
        .target(name: "BoundedMemory", dependencies: [.target(name: "BoundedMemoryNative", condition: .when(platforms: [.macOS]))], swiftSettings: memorySettings),
        .target(name: "ContentDigest", dependencies: [.product(name: "TelegramRust", package: "TelegramRust")]),
        .target(name: "PictureCompression", dependencies: [.product(name: "TelegramRust", package: "TelegramRust")]),
        .target(name: "UpdateDelta", dependencies: ["BoundedInflate", .product(name: "TelegramRust", package: "TelegramRust")]),
        .target(name: "WalletBackupEnvelopes", dependencies: ["ContentDigest"]),
        .target(name: "ZipArchive", dependencies: [.product(name: "TelegramRust", package: "TelegramRust")]),
        .testTarget(name: "BoundedInflateTests", dependencies: ["BoundedInflate", "BoundedInflateNative", .target(name: "Zlib", condition: .when(platforms: [.linux, .android]))]),
        .testTarget(name: "BoundedMemoryTests", dependencies: ["BoundedMemory"], swiftSettings: memorySettings),
        .testTarget(name: "ContentDigestTests", dependencies: ["ContentDigest"]),
        .testTarget(name: "PictureCompressionTests", dependencies: ["PictureCompression"]),
        .testTarget(name: "UpdateDeltaTests", dependencies: ["UpdateDelta", "ContentDigest"]),
        .testTarget(name: "WalletBackupEnvelopesTests", dependencies: ["ContentDigest", "WalletBackupEnvelopes"]),
        .testTarget(name: "ZipArchiveTests", dependencies: ["ZipArchive", .target(name: "BoundedInflate")]),
        .target(name: "Zlib", path: "Sources/zlib", publicHeadersPath: "include", linkerSettings: [.linkedLibrary("z", .when(platforms: [.linux, .android]))]),
    ]
)

if portableOnly {
    package.targets.removeAll { $0.name == "BoundedMemoryNative" }
    package.targets.first { $0.name == "BoundedMemory" }?.dependencies = []
}

#if os(Windows)
package.dependencies.append(.package(name: "PlatformServices", path: "../PlatformServices"))
package.targets.first { $0.name == "ZipArchive" }?.dependencies.append(.product(name: "PlatformServices", package: "PlatformServices"))
#endif
