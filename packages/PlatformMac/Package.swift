// swift-tools-version:5.5

import PackageDescription

let package = Package(
    name: "PlatformMac",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "PlatformMac", targets: ["PlatformMac", "PlatformLoom"]),
        .library(name: "AssetBytes", targets: ["AssetBytes"]),
        .library(name: "IsolatedBulk", targets: ["IsolatedBulk"]),
        .library(name: "IsolatedXPC", targets: ["IsolatedXPC"]),
        .library(name: "ServiceSandbox", targets: ["ServiceSandbox"]),
        .library(name: "PlatformAudioMac", targets: ["PlatformAudioMac"]),
        .library(name: "PlatformColorMac", targets: ["PlatformColorMac"]), .library(name: "PlatformTextMac", targets: ["PlatformTextMac"]),
        .library(name: "PlatformDocumentMac", targets: ["PlatformDocumentMac"]),
        .library(name: "PlatformFormulaMac", targets: ["PlatformFormulaMac"]),
        .library(name: "PlatformModelMac", targets: ["PlatformModelMac"]),
        .library(name: "PlatformGiftMac", targets: ["PlatformGiftMac"]),
        .library(name: "PlatformMediaMac", targets: ["PlatformMediaMac"]),
        .library(name: "PlatformRasterMac", targets: ["PlatformRasterMac"]),
    ],
    dependencies: [
        .package(name: "BoundedInflate", path: "../BoundedInflate"),
        .package(name: "Loom", path: "../Loom"),
        .package(name: "PlatformIsolation", path: "../PlatformIsolation"),
        .package(name: "PlatformServices", path: "../PlatformServices"),
        .package(name: "UniqueGiftRenderer", path: "../UniqueGiftRenderer"),
    ],
    targets: [
        .target(name: "AssetBytes", linkerSettings: [.linkedFramework("AVFoundation")]),
        .target(name: "PlatformColorMac", dependencies: [.product(name: "PlatformServices", package: "PlatformServices")]),
        .target(name: "PlatformTextMac", dependencies: [.product(name: "PlatformServices", package: "PlatformServices")]),
        .target(name: "MacKeyboardLayout"),
        .target(name: "PlatformMacSystem"),
        .target(name: "AudioDecodeNative", linkerSettings: [.linkedFramework("AudioToolbox")]),
        .target(name: "PlatformAudioMac", dependencies: ["AudioDecodeNative"]),
        .testTarget(name: "PlatformAudioMacTests", dependencies: ["AudioDecodeNative", "PlatformAudioMac"]),
        .target(
            name: "PlatformMediaNative",
            linkerSettings: [
                .linkedFramework("Accelerate"),
                .linkedFramework("CoreFoundation"),
                .linkedFramework("CoreGraphics"),
                .linkedFramework("CoreVideo"),
                .linkedFramework("Foundation"),
                .linkedFramework("IOSurface"),
            ]),
        .target(
            name: "PlatformMediaMac",
            dependencies: [
                "AssetBytes",
                "PlatformMediaNative",
                "PlatformRasterMac",
                .product(name: "BoundedMemory", package: "BoundedInflate"),
                .product(name: "PlatformServices", package: "PlatformServices"),
            ]),
        .target(name: "PlatformDocumentMac", dependencies: [.product(name: "BoundedMemory", package: "BoundedInflate")], linkerSettings: [.linkedFramework("AppKit"), .linkedFramework("PDFKit"), .linkedFramework("Vision")]),
        .testTarget(name: "PlatformDocumentMacTests", dependencies: ["PlatformDocumentMac"]),
        .target(
            name: "PlatformModelMac",
            dependencies: [
                "PlatformRasterMac",
                .product(name: "LoomModelPayload", package: "Loom"),
                .product(name: "LoomWireBytes", package: "Loom"),
            ],
            linkerSettings: [.linkedFramework("SceneKit"), .linkedFramework("ModelIO")]),
        .testTarget(
            name: "PlatformModelMacTests",
            dependencies: [
                "PlatformModelMac",
                .product(name: "LoomModelPayload", package: "Loom"),
            ]),
        .target(
            name: "IsolatedBulk",
            dependencies: [
                .product(name: "BoundedMemory", package: "BoundedInflate"),
                .product(name: "PlatformServices", package: "PlatformServices"),
            ]),
        .target(
            name: "IsolatedXPC",
            dependencies: [
                "IsolatedBulk",
                "ServiceSandbox",
                .product(name: "BoundedMemory", package: "BoundedInflate"),
                .product(name: "PlatformServices", package: "PlatformServices"),
            ]),
        .target(
            name: "PlatformFormulaMac",
            dependencies: [
                .product(name: "PlatformServices", package: "PlatformServices"),
            ]),
        .testTarget(
            name: "PlatformFormulaMacTests",
            dependencies: [
                "PlatformFormulaMac",
                .product(name: "PlatformServices", package: "PlatformServices"),
            ]),
        .target(
            name: "PlatformRasterMac",
            dependencies: [
                .product(name: "BoundedMemory", package: "BoundedInflate"),
            ]),
        .testTarget(
            name: "PlatformRasterMacTests",
            dependencies: [
                "PlatformRasterMac",
                .product(name: "BoundedMemory", package: "BoundedInflate"),
            ]),
        .target(
            name: "PlatformGiftMac",
            dependencies: [
                .product(name: "UniqueGiftRenderer", package: "UniqueGiftRenderer"),
            ]),
        .testTarget(
            name: "PlatformGiftMacTests",
            dependencies: [
                "PlatformGiftMac",
                .product(name: "UniqueGiftRenderer", package: "UniqueGiftRenderer"),
            ]),
        .target(
            name: "PlatformMac",
            dependencies: [
                "IsolatedXPC",
                "PlatformMacSystem",
                "AssetBytes",
                "MacKeyboardLayout",
                "PlatformColorMac",
                "PlatformFormulaMac",
                "PlatformRasterMac",
                .product(name: "PlatformServices", package: "PlatformServices"),
            ],
            path: "Sources/PlatformMac"),
        .target(
            name: "PlatformLoom",
            dependencies: [
                "PlatformMac",
                .product(name: "LoomGlassHosting", package: "Loom"),
            ]),
        .target(name: "ServiceSandbox", linkerSettings: [.linkedFramework("Security")]),
        .testTarget(name: "ServiceSandboxTests", dependencies: ["ServiceSandbox"]),
        .testTarget(
            name: "IsolatedXPCTests",
            dependencies: [
                "IsolatedXPC",
                .product(name: "BoundedMemory", package: "BoundedInflate"),
                .product(name: "IsolatedServiceChecks", package: "PlatformIsolation"),
                .product(name: "PlatformServices", package: "PlatformServices"),
            ]),
        .testTarget(
            name: "PlatformMacTests",
            dependencies: [
                "AssetBytes",
                "PlatformLoom",
                "PlatformMac",
                .product(name: "LoomUIShared", package: "Loom"),
                .product(name: "LoomCompiler", package: "Loom"),
            ],
            resources: [.copy("AudioFixtures")]),
    ]
)
