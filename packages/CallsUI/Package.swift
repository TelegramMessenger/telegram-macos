// swift-tools-version:5.9

import PackageDescription

let deps: [(String, String)] = [
    ("AppAnalytics", "../AppAnalytics"),
    ("SharedCore", "../SharedCore"),
    ("TelegramTheme", "../TelegramTheme"),
    ("TelegramContext", "../TelegramContext"),
    ("TelegramUtils", "../TelegramUtils"),
    ("MediaPlayerCore", "../MediaPlayerCore"),
    ("LottiePlayer", "../LottiePlayer"),
    ("AudioRecording", "../AudioRecording"),
    ("TelegramCallsCore", "../TelegramCallsCore"),
    ("CallCaptions", "../CallCaptions"),
    ("PrivateCallScreen", "../PrivateCallScreen"),
    ("CallVideoLayer", "../CallVideoLayer"),
    ("BasicAlerts", "../BasicAlerts"),
    ("NoticeModals", "../NoticeModals"),
    ("SystemPermissions", "../SystemPermissions"),
    ("InputDataUI", "../InputDataUI"),
    ("HiddenChatHooks", "../HiddenChatHooks"),
    ("ShortPeerRow", "../ShortPeerRow"),
    ("TgVoipWebrtc", "../../submodules/tgcalls"),
    ("PerfLab", "../PerfLab"),
    ("SceneEffects", "../SceneEffects"),
]

let package = Package(
    name: "CallsUI",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "CallsUI", targets: ["CallsUI"]),
    ],
    dependencies: [
        .package(name: "TelegramVoip", path: "../../submodules/telegram-ios/submodules/TelegramVoip"),
        .package(name: "Loom", path: "../Loom"),
        .package(name: "LoomTelegram", path: "../LoomTelegram"),
        .package(name: "rnoise", path: "../../submodules/telegram-ios/third-party/rnnoise"),
    ] + deps.map { .package(name: $0.0, path: $0.1) },
    targets: [
        .target(
            name: "CallsUI",
            dependencies: [
                .product(name: "TelegramVoip", package: "TelegramVoip", condition: nil),
                .product(name: "LoomCore", package: "Loom"),
                .product(name: "LoomTelegram", package: "LoomTelegram"),
                .product(name: "LoomUI", package: "Loom"),
            ] + deps.map { .product(name: $0.0, package: $0.0, condition: nil) },
            path: "Sources/CallsUI",
            exclude: ["Loom"],
            swiftSettings: [.unsafeFlags(["-Xcc", "-DWEBRTC_MAC=1"])], plugins: [.plugin(name: "LoomScreensPlugin", package: "LoomTelegram")]),
        .testTarget(
            name: "CallsUITests",
            dependencies: [
                "CallsUI",
                .product(name: "NoticeModals", package: "NoticeModals"),
                .product(name: "LoomCore", package: "Loom"),
                .product(name: "SharedCore", package: "SharedCore"),
                .product(name: "TelegramContext", package: "TelegramContext"),
                .product(name: "TelegramTheme", package: "TelegramTheme"),
                .product(name: "rnoise", package: "rnoise"),
            ]),
    ]
)
