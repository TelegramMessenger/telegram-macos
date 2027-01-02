// swift-tools-version:5.5
import PackageDescription
import Foundation

let mac: TargetDependencyCondition = .when(platforms: [.macOS])
let onAndroid = (ProcessInfo.processInfo.environment["LOOM_ANDROID_HOST"] ?? "") != ""

let package = Package(
    name: "DocumentXPC",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "DocumentRecords", targets: ["DocumentRecords"]),
        .library(name: "DocumentXPC", targets: ["DocumentXPC"]),
        .library(name: "DocumentServer", targets: ["DocumentServer"]),
    ],
    dependencies: [
        .package(name: "BoundedInflate", path: "../BoundedInflate"),
        .package(name: "LoomTelegramAPI", path: "../LoomTelegramAPI"),
        .package(name: "PlatformMac", path: "../PlatformMac"),
        .package(name: "PlatformServices", path: "../PlatformServices"),
        .package(name: "Strings", path: "../Strings"),
        .package(name: "Svg", path: "../Svg"),
        .package(name: "SwiftMath", path: "../SwiftMath"),
        .package(name: "TelegramRust", path: "../TelegramRust"),
    ],
    targets: [
        .target(name: "DocumentRecords", dependencies: [.product(name: "TelegramRust", package: "TelegramRust")]),
        .target(name: "DocumentMessages", dependencies: ["DocumentRecords"]),
        .target(name: "DocumentContactCore", dependencies: ["DocumentRecords", .product(name: "TelegramRust", package: "TelegramRust")]),
        .target(name: "DocumentTextCore", dependencies: ["DocumentRecords", .product(name: "TextDetection", package: "LoomTelegramAPI"), .product(name: "TelegramRust", package: "TelegramRust")]),
        .target(name: "DocumentImportCore", dependencies: ["DocumentMessages", "DocumentRecords", "DocumentContactCore", "DocumentTextCore", .product(name: "PhoneNumbers", package: "Strings"), .product(name: "TelegramRust", package: "TelegramRust")]),
        .target(name: "DocumentClientCore", dependencies: ["DocumentRecords", .product(name: "ContentDigest", package: "BoundedInflate"), .product(name: "PlatformServices", package: "PlatformServices")]),
        .target(name: "DocumentXPC", dependencies: [
            "DocumentClientCore",
            "DocumentMessages",
            "DocumentRecords",
            .product(name: "ContentDigest", package: "BoundedInflate"),
            .product(name: "IsolatedBulk", package: "PlatformMac", condition: mac),
            .product(name: "MacPixels", package: "PlatformMac", condition: mac),
            .product(name: "PlatformRasterMac", package: "PlatformMac", condition: mac),
            .product(name: "PlatformServices", package: "PlatformServices"),
            .product(name: "TelegramRust", package: "TelegramRust")
        ], exclude: [onAndroid ? "Mac" : "Portable"], linkerSettings: [.linkedFramework("AppKit", .when(platforms: [.macOS])), .linkedFramework("IOSurface", .when(platforms: [.macOS]))]),
        .target(name: "DocumentNative", linkerSettings: [.linkedFramework("CoreServices"), .linkedFramework("CoreVideo")]),
        .target(name: "DocumentServer", dependencies: ["DocumentXPC", "DocumentMessages", "DocumentImportCore", "DocumentNative", "DocumentTextCore", .product(name: "MacPixels", package: "PlatformMac"), .product(name: "PlatformDocumentMac", package: "PlatformMac"), .product(name: "PlatformFormulaMac", package: "PlatformMac"), .product(name: "PlatformRasterMac", package: "PlatformMac"), "Svg", "SwiftMath", .product(name: "BoundedInflateNative", package: "BoundedInflate"), .product(name: "BoundedMemory", package: "BoundedInflate"), .product(name: "IsolatedXPC", package: "PlatformMac"), .product(name: "PlatformServices", package: "PlatformServices")], linkerSettings: [.linkedFramework("CoreVideo"), .linkedFramework("Accelerate")]),
        .testTarget(name: "DocumentRecordsTests", dependencies: ["DocumentRecords", "DocumentContactCore"]),
        .testTarget(name: "DocumentClientCoreTests", dependencies: ["DocumentClientCore", "DocumentRecords", .product(name: "PlatformServices", package: "PlatformServices")]),
        .testTarget(name: "DocumentTextCoreTests", dependencies: ["DocumentTextCore", "DocumentRecords", .product(name: "TelegramRust", package: "TelegramRust")]),
        .testTarget(name: "DocumentMessagesTests", dependencies: ["DocumentMessages", "DocumentRecords"]),
        .testTarget(name: "DocumentImportCoreTests", dependencies: ["DocumentImportCore", "DocumentMessages", "DocumentRecords"]),
        .testTarget(name: "DocumentXPCTests", dependencies: ["DocumentXPC", "DocumentContactCore", "DocumentImportCore", "DocumentTextCore", "DocumentServer", "DocumentNative", .product(name: "BoundedMemory", package: "BoundedInflate"), .product(name: "ContentDigest", package: "BoundedInflate"), .product(name: "IsolatedBulk", package: "PlatformMac"), .product(name: "MacPixels", package: "PlatformMac"), .product(name: "PlatformDocumentMac", package: "PlatformMac"), .product(name: "PlatformMac", package: "PlatformMac"), .product(name: "PlatformRasterMac", package: "PlatformMac"), .product(name: "PlatformServices", package: "PlatformServices")]),
    ],
    cxxLanguageStandard: .cxx20
)

#if os(Linux) || os(Windows)
let includeDocumentIcons = true
let services = ["DocumentService", "DocumentFastService", "DocumentRecognitionService"]
let process = Target.Dependency.product(name: "IsolatedProcess", package: "PlatformIsolation")
let platform = Target.Dependency.product(name: "PlatformServices", package: "PlatformServices")
let windows = Target.Dependency.product(name: "PlatformWindows", package: "PlatformServices", condition: .when(platforms: [.windows]))
let macOnly: Set<String> = ["DocumentNative", "DocumentServer", "DocumentXPCTests"]
let wallpaperDependencies: [Target.Dependency] = [.product(name: "BoundedInflateNative", package: "BoundedInflate")]
#if os(Linux)
let otherRecognition = "WindowsRecognitionService.swift", otherTests: [String] = []
#else
let otherRecognition = "LinuxRecognitionService.swift", otherTests = ["LinuxRecognitionTests.swift"]
#endif
package.dependencies.removeAll { $0.name == "PlatformMac" }
package.dependencies.append(.package(name: "PlatformIsolation", path: "../PlatformIsolation"))
package.targets.removeAll { macOnly.contains($0.name) }
for target in package.targets where target.name == "DocumentXPC" {
    target.linkerSettings = nil
    target.exclude = ["Mac"]
    target.dependencies.removeAll {
        guard case let .productItem(_, package, _, _) = $0 else { return false }
        return package == "PlatformMac"
    }
}
package.targets.append(.target(name: "DocumentPDF", dependencies: ["Svg", .product(name: "BoundedInflate", package: "BoundedInflate"), .product(name: "PathRaster", package: "PlatformServices"), .product(name: "PictureCompression", package: "BoundedInflate"), .product(name: "TelegramRust", package: "TelegramRust")]))
package.targets.append(.testTarget(name: "DocumentPDFTests", dependencies: ["DocumentPDF", "Svg"]))
package.targets.append(.target(name: "DocumentPortableServer", dependencies: [
    "DocumentIcons",
    .product(name: "TelegramRust", package: "TelegramRust"),
    "DocumentImportCore", "DocumentMessages", "DocumentPDF", "DocumentRecords", "DocumentTextCore", "DocumentXPC", "Svg", "SwiftMath", platform
] + wallpaperDependencies))
package.products = package.targets.filter { $0.type == .regular }.map { .library(name: $0.name, targets: [$0.name]) }
package.products += services.map { .executable(name: $0, targets: [$0]) }
package.targets += services.map { .executableTarget(name: $0, dependencies: ["DocumentPortableServer", "DocumentXPC", process], exclude: $0 == "DocumentRecognitionService" ? [otherRecognition] : []) }
package.targets.append(.testTarget(name: "DocumentXPCTests", dependencies: ["DocumentXPC", "DocumentRecords", .product(name: "PlatformServices", package: "PlatformServices")], sources: ["DocumentPoisonCoherenceTests.swift", "DocumentPoisonRecoveryTests.swift"]))
#if os(Linux)
package.targets.append(.target(name: "CLinuxOCR", linkerSettings: [.linkedLibrary("dl")]))
package.targets.first { $0.name == "DocumentRecognitionService" }?.dependencies += ["CLinuxOCR", "DocumentImportCore"]
#endif
#if os(Windows)
package.targets.append(.target(name: "DocumentWindowsPDFNative", linkerSettings: ["ole32", "runtimeobject"].map { .linkedLibrary($0) }))
package.products.append(.library(name: "DocumentWindowsPDFNative", targets: ["DocumentWindowsPDFNative"]))
package.targets.first { $0.name == "DocumentPortableServer" }?.dependencies += ["DocumentWindowsPDFNative"]
#endif
package.targets.first { $0.name == "DocumentRecognitionService" }?.dependencies += [platform, windows]
package.targets.append(.testTarget(name: "DocumentProcessTests", dependencies: ["DocumentXPC", process, platform, windows, .product(name: "IsolatedServiceChecks", package: "PlatformIsolation")] + services.map { .target(name: $0) }, exclude: otherTests))
#if os(Windows)
package.targets.last?.dependencies.append("DocumentWindowsPDFNative")
#endif
#else
let includeDocumentIcons = onAndroid
#if os(macOS)
let portableOnly = !onAndroid && ProcessInfo.processInfo.environment["LOOM_PORTABLE"] == "1" && (ProcessInfo.processInfo.environment["TELEGRAM_ENGINE"] ?? "").isEmpty
#else
let portableOnly = true
#endif

if portableOnly {
    package.dependencies.removeAll { !["BoundedInflate", "LoomTelegramAPI", "PlatformServices", "Strings", "TelegramRust"].contains($0.name) }
    package.targets.removeAll { ["DocumentXPC", "DocumentNative", "DocumentServer", "DocumentXPCTests"].contains($0.name) }
    package.products = package.targets.filter { $0.type == .regular }.map { .library(name: $0.name, targets: [$0.name]) }
}
#endif
if includeDocumentIcons {
    package.dependencies.append(.package(name: "Loom", path: "../Loom"))
    package.targets.append(.target(name: "DocumentIcons", dependencies: ["DocumentRecords", "Svg", .product(name: "PlatformServices", package: "PlatformServices"), .product(name: "TelegramRust", package: "TelegramRust")]))
    package.products.append(.library(name: "DocumentIcons", targets: ["DocumentIcons"]))
}
