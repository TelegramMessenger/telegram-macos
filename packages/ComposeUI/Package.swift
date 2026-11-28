// swift-tools-version:5.5

import PackageDescription

let deps: [(String, String)] = [
    ("SharedCore", "../SharedCore"),
    ("HiddenChats", "../HiddenChats"),
    ("TelegramTheme", "../TelegramTheme"),
    ("TelegramContext", "../TelegramContext"),
    ("TelegramUtils", "../TelegramUtils"),
    ("TelegramMediaUtils", "../TelegramMediaUtils"),
    ("AvatarUI", "../AvatarUI"),
    ("GeneralRows", "../GeneralRows"),
    ("ShortPeerRow", "../ShortPeerRow"),
    ("InputDataUI", "../InputDataUI"),
    ("TGModernGrowingTextView", "../TGModernGrowingTextView"),
    ("AlertsUI", "../AlertsUI"),
    ("LocalAnimations", "../LocalAnimations"),
    ("FilePanels", "../FilePanels"),
    ("AvatarEditorUI", "../AvatarEditorUI"),
    ("PremiumUI", "../PremiumUI"),
    ("InactiveChannelsUI", "../InactiveChannelsUI"),
    ("SelectPeersUI", "../SelectPeersUI"),
    ("AppAnalytics", "../AppAnalytics"),
]

let package = Package(
    name: "ComposeUI",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "ComposeUI", targets: ["ComposeUI"]),
    ],
    dependencies: [
        .package(name: "rnoise", path: "../../submodules/telegram-ios/third-party/rnnoise"),
    ] + deps.map { .package(name: $0.0, path: $0.1) },
    targets: [
        .target(
            name: "ComposeUI",
            dependencies: [
            ] + deps.map { .product(name: $0.0, package: $0.0, condition: nil) },
            path: "Sources/ComposeUI"),
        .testTarget(
            name: "ComposeUITests",
            dependencies: [
                "ComposeUI",
                .product(name: "SharedCore", package: "SharedCore"),
                .product(name: "rnoise", package: "rnoise", condition: nil),
            ],
            path: "Tests/ComposeUITests"),
    ]
)
