// swift-tools-version:5.5
import PackageDescription

let package = Package(
    name: "DocumentXPC",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "DocumentXPC", targets: ["DocumentXPC"]),
        .library(name: "DocumentServer", targets: ["DocumentServer"]),
    ],
    dependencies: [
        .package(name: "BoundedInflate", path: "../BoundedInflate"),
        .package(name: "LoomTelegramAPI", path: "../LoomTelegramAPI"),
        .package(name: "PlatformMac", path: "../PlatformMac"),
        .package(name: "PlatformServices", path: "../PlatformServices"),
        .package(name: "Svg", path: "../Svg"),
        .package(name: "SwiftMath", path: "../SwiftMath"),
        .package(name: "libphonenumber", path: "../../submodules/telegram-ios/submodules/libphonenumber"),
    ],
    targets: [
        .target(
            name: "OCR",
            dependencies: [],
            path: "Sources/OCR",
            publicHeadersPath: "PublicHeaders",
            cSettings: [
                .headerSearchPath("PublicHeaders/ocr"),
            ]),
        .target(
            name: "TGPassportMRZ",
            dependencies: [],
            path: "Sources/TGPassportMRZ",
            publicHeadersPath: "."),
        .target(name: "DocumentRecords"),
        .target(name: "DocumentMessages", dependencies: ["DocumentRecords"]),
        .target(name: "DocumentContactCore", dependencies: ["DocumentRecords"]),
        .target(name: "DocumentTextCore", dependencies: ["DocumentRecords", .product(name: "TextDetection", package: "LoomTelegramAPI")]),
        .target(name: "DocumentImportCore", dependencies: ["DocumentMessages", "DocumentRecords", "DocumentContactCore", "DocumentTextCore"]),
        .target(name: "DocumentXPC", dependencies: [
            "DocumentMessages",
            "DocumentNative",
            "DocumentRecords",
            .product(name: "BoundedMemory", package: "BoundedInflate"),
            .product(name: "ContentDigest", package: "BoundedInflate"),
            .product(name: "IsolatedBulk", package: "PlatformMac"),
            .product(name: "PlatformServices", package: "PlatformServices")
        ], linkerSettings: [.linkedFramework("AppKit"), .linkedFramework("IOSurface"), .linkedLibrary("sqlite3")]),
        .target(name: "DocumentNative", dependencies: [.product(name: "BoundedMemory", package: "BoundedInflate")], linkerSettings: [.linkedFramework("CoreGraphics"), .linkedFramework("CoreServices"), .linkedFramework("CoreVideo"), .linkedFramework("IOSurface"), .linkedLibrary("sqlite3")]),
        .target(name: "DocumentServer", dependencies: ["DocumentXPC", "DocumentContactCore", "DocumentImportCore", "DocumentNative", .product(name: "PlatformFormulaMac", package: "PlatformMac"), "Svg", "SwiftMath", "OCR", "TGPassportMRZ", "libphonenumber", .product(name: "BoundedInflateNative", package: "BoundedInflate"), .product(name: "BoundedMemory", package: "BoundedInflate"), .product(name: "IsolatedXPC", package: "PlatformMac"), .product(name: "PlatformServices", package: "PlatformServices")], linkerSettings: [.linkedFramework("PDFKit"), .linkedFramework("Vision"), .linkedFramework("CoreVideo"), .linkedFramework("Accelerate")]),
        .testTarget(name: "DocumentRecordsTests", dependencies: ["DocumentRecords", "DocumentContactCore"]),
        .testTarget(name: "DocumentTextCoreTests", dependencies: ["DocumentTextCore", "DocumentRecords"]),
        .testTarget(name: "DocumentMessagesTests", dependencies: ["DocumentMessages", "DocumentRecords"]),
        .testTarget(name: "DocumentImportCoreTests", dependencies: ["DocumentImportCore", "DocumentMessages", "DocumentRecords"]),
        .testTarget(name: "DocumentXPCTests", dependencies: ["DocumentXPC", "DocumentContactCore", "DocumentTextCore", "DocumentServer", "DocumentNative", "libphonenumber", .product(name: "BoundedMemory", package: "BoundedInflate"), .product(name: "IsolatedBulk", package: "PlatformMac"), .product(name: "PlatformMac", package: "PlatformMac"), .product(name: "PlatformServices", package: "PlatformServices")]),
    ],
    cxxLanguageStandard: .cxx20
)
