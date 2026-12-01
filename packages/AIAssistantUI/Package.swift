// swift-tools-version:5.5

import PackageDescription

let deps: [(String, String)] = [
    ("DocumentXPC", "../DocumentXPC"),
    ("SharedCore", "../SharedCore"),
    ("GeneralRows", "../GeneralRows"),
    ("TelegramContext", "../TelegramContext"),
    ("TelegramUtils", "../TelegramUtils"),
    ("TelegramTheme", "../TelegramTheme"),
    ("InputDataUI", "../InputDataUI"),
    ("AlertsUI", "../AlertsUI"),
    ("ChatModeTypes", "../ChatModeTypes"),
    ("LocalAgent", "../LocalAgent"),
    ("LockdownMode", "../LockdownMode"),
    ("LocalAnimations", "../LocalAnimations"),
    ("AvatarUI", "../AvatarUI"),
    ("InlineStickerLayer", "../InlineStickerLayer"),
    ("TelegramMedia", "../TelegramMedia"),
    ("DiceCache", "../DiceCache"),
    ("NeuralActivityUI", "../NeuralActivityUI"),
]

let package = Package(
    name: "AIAssistantUI",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "AIAssistantUI", targets: ["AIAssistantUI"]),
    ],
    dependencies: [
    ] + deps.map { .package(name: $0.0, path: $0.1) },
    targets: [
        .target(
            name: "AIAssistantUI",
            dependencies: [
            ] + deps.map { .product(name: $0.0, package: $0.0, condition: nil) },
            path: "Sources/AIAssistantUI",
            resources: [.copy("Resources/DictatorLogo.png")]),
        .testTarget(
            name: "AIAssistantUITests",
            dependencies: ["AIAssistantUI"],
            path: "Tests/AIAssistantUITests")
    ]
)
