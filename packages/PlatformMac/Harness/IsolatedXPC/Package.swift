// swift-tools-version:5.9

import PackageDescription

let package = Package(
    name: "IsolatedXPCHarness",
    platforms: [.macOS(.v10_15)],
    dependencies: [
        .package(name: "LiveCaptions", path: "../../../LiveCaptions"),
        .package(name: "LoomCompilerXPC", path: "../../../LoomCompilerXPC"),
        .package(name: "ModelPreviewUI", path: "../../../ModelPreviewUI"),
        .package(name: "PlatformIsolation", path: "../../../PlatformIsolation"),
        .package(name: "PlatformMac", path: "../.."),
        .package(name: "TelegramXPC", path: "../../../TelegramXPC"),
    ],
    targets: [
        .executableTarget(name: "Host", dependencies: [
            .product(name: "AudioDecodeXPC", package: "TelegramXPC"),
            .product(name: "CodeHighlightXPC", package: "TelegramXPC"),
            .product(name: "IsolatedServiceChecks", package: "PlatformIsolation"),
            .product(name: "LiveCaptions", package: "LiveCaptions"),
            .product(name: "LoomAssetHelper", package: "LoomCompilerXPC"),
            .product(name: "LoomCompilerXPC", package: "LoomCompilerXPC"),
            .product(name: "LottieRenderCore", package: "TelegramXPC"),
            .product(name: "LottieRenderXPC", package: "TelegramXPC"),
            .product(name: "ModelPreviewCore", package: "ModelPreviewUI"),
            .product(name: "PlatformMac", package: "PlatformMac"),
        ]),
        .executableTarget(name: "AudioDecodeService", dependencies: [.product(name: "AudioDecodeServer", package: "TelegramXPC")]),
        .executableTarget(name: "CodeHighlightService", dependencies: [.product(name: "CodeHighlightServer", package: "TelegramXPC")]),
        .executableTarget(name: "LiveCaptionsService", dependencies: [.product(name: "LiveCaptionsServer", package: "LiveCaptions")]),
        .executableTarget(name: "LoomAssetService", dependencies: [.product(name: "LoomAssetHelperServer", package: "LoomCompilerXPC")]),
        .executableTarget(name: "LoomCMSVerifier", dependencies: [.product(name: "LoomCMSHelperServer", package: "LoomCompilerXPC")]),
        .executableTarget(name: "LoomCompileService", dependencies: [.product(name: "LoomCompilerServer", package: "LoomCompilerXPC")]),
        .executableTarget(name: "LottieRenderService", dependencies: [.product(name: "LottieRenderServer", package: "TelegramXPC")]),
        .executableTarget(name: "ModelPreviewService", dependencies: [.product(name: "ModelPreviewImport", package: "ModelPreviewUI")]),
        .executableTarget(name: "XPCFixtureHelper", dependencies: [
            .product(name: "IsolatedServiceChecks", package: "PlatformIsolation"),
            .product(name: "IsolatedXPC", package: "PlatformMac"),
        ]),
    ]
)
