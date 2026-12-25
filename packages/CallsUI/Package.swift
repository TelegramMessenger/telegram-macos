// swift-tools-version:5.9

import PackageDescription

let deps: [(String, String)] = [
    ("AppAnalytics", "../AppAnalytics"),
    ("SharedCore", "../SharedCore"),
    ("TelegramTheme", "../TelegramTheme"),
    ("TelegramContext", "../TelegramContext"),
    ("TelegramMediaImages", "../TelegramMediaImages"),
    ("TelegramUtils", "../TelegramUtils"),
    ("MediaPlayerCore", "../MediaPlayerCore"),
    ("LottiePlayer", "../LottiePlayer"),
    ("OnDeviceSpeech", "../OnDeviceSpeech"),
    ("TelegramCallsCore", "../TelegramCallsCore"),
    ("PrivateCallScreen", "../PrivateCallScreen"),
    ("CallVideoLayer", "../CallVideoLayer"),
    ("FeatureNavigation", "../FeatureNavigation"),
    ("InputDataUI", "../InputDataUI"),
    ("TgVoipWebrtc", "../../submodules/tgcalls"),
]

let package = Package(
    name: "CallsUI",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "CallsUI", targets: ["CallsUI"]),
    ],
    dependencies: [
        .package(name: "PlatformServices", path: "../PlatformServices"), .package(name: "TelegramCoreBackend", path: "../TelegramCoreBackend"),
        .package(name: "Loom", path: "../Loom"),
        .package(name: "LoomTelegram", path: "../LoomTelegram"), .package(name: "LoomAppKit", path: "../LoomAppKit"),
    ] + deps.map { .package(name: $0.0, path: $0.1) },
    targets: [
        .target(
            name: "CallsUI",
            dependencies: [
                .product(name: "TelegramScreenBackend", package: "TelegramCoreBackend"),
                .product(name: "LoomCore", package: "Loom"),
                .product(name: "LoomUI", package: "Loom"), .product(name: "PlatformServices", package: "PlatformServices"),
            ] + deps.map { .product(name: $0.0, package: $0.0, condition: nil) },
            path: "Sources/CallsUI",
            exclude: ["Loom"],
            swiftSettings: [.unsafeFlags(["-Xcc", "-DWEBRTC_MAC=1"])], plugins: [.plugin(name: "LoomScreensPlugin", package: "LoomTelegram")]),
        .testTarget(
            name: "CallsUITests",
            dependencies: [
                "CallsUI",
                .product(name: "InputDataUI", package: "InputDataUI"),
                .product(name: "LoomCore", package: "Loom"),
                .product(name: "LoomTelegram", package: "LoomTelegram"),
                .product(name: "LoomUI", package: "Loom"),
                .product(name: "SharedCore", package: "SharedCore"),
                .product(name: "TelegramCallsCore", package: "TelegramCallsCore"),
                .product(name: "TelegramContext", package: "TelegramContext"),
                .product(name: "TelegramTheme", package: "TelegramTheme"), .product(name: "LoomAppKit", package: "LoomAppKit"),
            ]),
    ]
)
