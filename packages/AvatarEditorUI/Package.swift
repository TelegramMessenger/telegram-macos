// swift-tools-version:5.9

import PackageDescription

#if !os(macOS)
let package = Package(name: "AvatarEditorUI", targets: [
    .target(name: "AvatarEditorUI", path: "Sources/AvatarEditorUI/FrameSequence"),
    .testTarget(name: "AvatarEditorUITests", dependencies: ["AvatarEditorUI"],
                path: "Tests/AvatarEditorUITests/FrameSequence"),
])
#else
let deps: [(String, String)] = [
    ("SharedCore", "../SharedCore"),
    ("InputDataUI", "../InputDataUI"),
    ("TelegramUtils", "../TelegramUtils"),
    ("TelegramTheme", "../TelegramTheme"),
    ("TelegramContext", "../TelegramContext"),
    ("LottiePlayer", "../LottiePlayer"),
    ("TelegramMediaImages", "../TelegramMediaImages"),
    ("TelegramMedia", "../TelegramMedia"),
]

let package = Package(
    name: "AvatarEditorUI",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "AvatarEditorUI", targets: ["AvatarEditorUI"]),
    ],
    dependencies: [
        .package(name: "Loom", path: "../Loom"),
        .package(name: "LoomTelegram", path: "../LoomTelegram"),
    ] + deps.map { .package(name: $0.0, path: $0.1) },
    targets: [
        .target(
            name: "AvatarEditorUI",
            dependencies: [
                .product(name: "LoomCore", package: "Loom"),
                .product(name: "LoomTelegram", package: "LoomTelegram"),
                .product(name: "LoomUI", package: "Loom"),
            ] + deps.map { .product(name: $0.0, package: $0.0, condition: nil) },
            path: "Sources/AvatarEditorUI",
            exclude: ["Loom"], plugins: [.plugin(name: "LoomScreensPlugin", package: "LoomTelegram")]),
        .testTarget(
            name: "AvatarEditorUITests",
            dependencies: [
                "AvatarEditorUI",
                .product(name: "SharedCore", package: "SharedCore"),
                .product(name: "TelegramContext", package: "TelegramContext"),
            ]),
    ]
)
#endif
