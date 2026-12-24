// swift-tools-version:5.5
import PackageDescription
import Foundation

let mac: TargetDependencyCondition = .when(platforms: [.macOS])

let package = Package(
    name: "DocumentXPC",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "DocumentXPC", targets: ["DocumentXPC"]),
        .library(name: "DocumentServer", targets: ["DocumentServer"]),
    ],
    dependencies: [
        .package(name: "BoundedInflate", path: "../BoundedInflate"),
        .package(name: "Loom", path: "../Loom"),
        .package(name: "LoomTelegramAPI", path: "../LoomTelegramAPI"),
        .package(name: "PlatformMac", path: "../PlatformMac"),
        .package(name: "PlatformServices", path: "../PlatformServices"),
        .package(name: "Svg", path: "../Svg"),
        .package(name: "SwiftMath", path: "../SwiftMath"),
        .package(name: "libphonenumber", path: "../../submodules/telegram-ios/submodules/libphonenumber"),
    ],
    targets: [
        .target(name: "DocumentRecords"),
        .target(name: "DocumentMessages", dependencies: ["DocumentRecords"]),
        .target(name: "DocumentContactCore", dependencies: ["DocumentRecords"]),
        .target(name: "DocumentTextCore", dependencies: ["DocumentRecords", .product(name: "TextDetection", package: "LoomTelegramAPI")]),
        .target(name: "DocumentImportCore", dependencies: ["DocumentMessages", "DocumentRecords", "DocumentContactCore", "DocumentTextCore"]),
        .target(name: "DocumentXPC", dependencies: [
            "DocumentMessages",
            .target(name: "DocumentNative", condition: mac),
            "DocumentRecords",
            .product(name: "BoundedMemory", package: "BoundedInflate"),
            .product(name: "ContentDigest", package: "BoundedInflate"),
            .product(name: "IsolatedBulk", package: "PlatformMac", condition: mac),
            .product(name: "LoomCore", package: "Loom", condition: .when(platforms: [.linux, .windows, .android])),
            .product(name: "PlatformRasterMac", package: "PlatformMac", condition: mac),
            .product(name: "PlatformServices", package: "PlatformServices")
        ], linkerSettings: [.linkedFramework("AppKit"), .linkedFramework("IOSurface"), .linkedLibrary("sqlite3")]),
        .target(name: "DocumentNative", linkerSettings: [.linkedFramework("CoreServices"), .linkedFramework("CoreVideo"), .linkedLibrary("sqlite3")]),
        .target(name: "DocumentServer", dependencies: ["DocumentXPC", "DocumentContactCore", "DocumentImportCore", "DocumentNative", "DocumentTextCore", .product(name: "PlatformDocumentMac", package: "PlatformMac"), .product(name: "PlatformFormulaMac", package: "PlatformMac"), .product(name: "PlatformRasterMac", package: "PlatformMac"), "Svg", "SwiftMath", "libphonenumber", .product(name: "BoundedInflateNative", package: "BoundedInflate"), .product(name: "BoundedMemory", package: "BoundedInflate"), .product(name: "IsolatedXPC", package: "PlatformMac"), .product(name: "PlatformServices", package: "PlatformServices")], linkerSettings: [.linkedFramework("CoreVideo"), .linkedFramework("Accelerate")]),
        .testTarget(name: "DocumentRecordsTests", dependencies: ["DocumentRecords", "DocumentContactCore"]),
        .testTarget(name: "DocumentTextCoreTests", dependencies: ["DocumentTextCore", "DocumentRecords"]),
        .testTarget(name: "DocumentMessagesTests", dependencies: ["DocumentMessages", "DocumentRecords"]),
        .testTarget(name: "DocumentImportCoreTests", dependencies: ["DocumentImportCore", "DocumentMessages", "DocumentRecords"]),
        .testTarget(name: "DocumentXPCTests", dependencies: ["DocumentXPC", "DocumentContactCore", "DocumentImportCore", "DocumentTextCore", "DocumentServer", "DocumentNative", "libphonenumber", .product(name: "BoundedMemory", package: "BoundedInflate"), .product(name: "ContentDigest", package: "BoundedInflate"), .product(name: "IsolatedBulk", package: "PlatformMac"), .product(name: "PlatformMac", package: "PlatformMac"), .product(name: "PlatformRasterMac", package: "PlatformMac"), .product(name: "PlatformServices", package: "PlatformServices")]),
    ],
    cxxLanguageStandard: .cxx20
)

#if os(macOS)
let portableOnly = ProcessInfo.processInfo.environment["LOOM_PORTABLE"] == "1"
#else
let portableOnly = true
#endif

if portableOnly {
    package.dependencies.removeAll { $0.name != "LoomTelegramAPI" }
    package.targets.removeAll { ["DocumentXPC", "DocumentNative", "DocumentServer", "DocumentXPCTests"].contains($0.name) }
    package.products = package.targets.filter { $0.type == .regular }.map { .library(name: $0.name, targets: [$0.name]) }
}
