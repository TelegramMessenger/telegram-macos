// swift-tools-version:5.9

import PackageDescription

let deps: [(String, String)] = [
    ("TelegramMediaUtils", "../TelegramMediaUtils"),
    ("ShortPeerRow", "../ShortPeerRow"),
    ("SharedCore", "../SharedCore"),
    ("HiddenChats", "../HiddenChats"),
    ("TelegramTheme", "../TelegramTheme"),
    ("TelegramContext", "../TelegramContext"),
    ("TelegramUtils", "../TelegramUtils"),
    ("InputDataUI", "../InputDataUI"),
    ("AlertsUI", "../AlertsUI"),
    ("FilePanels", "../FilePanels"),
    ("MessageTextUtils", "../MessageTextUtils"),
    ("AppAnalytics", "../AppAnalytics"),
]

let package = Package(
    name: "ChatExportUI",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "ChatExportUI", targets: ["ChatExportUI"]),
    ],
    dependencies: [
        .package(name: "Loom", path: "../Loom"),
        .package(name: "LoomTelegram", path: "../LoomTelegram"),
        .package(name: "rnoise", path: "../../submodules/telegram-ios/third-party/rnnoise"),
    ] + deps.map { .package(name: $0.0, path: $0.1) },
    targets: [
        .target(
            name: "ExportArchive",
            path: "Sources/ExportArchive"),
        .target(
            name: "ChatExportUI",
            dependencies: [
                "ExportArchive",
                .product(name: "LoomCore", package: "Loom"),
                .product(name: "LoomTelegram", package: "LoomTelegram"),
                .product(name: "LoomUI", package: "Loom")
            ] + deps.map { .product(name: $0.0, package: $0.0, condition: nil) },
            path: "Sources/ChatExportUI",
            exclude: ["Loom"], plugins: [.plugin(name: "LoomScreensPlugin", package: "LoomTelegram")]),
        .testTarget(
            name: "ExportArchiveTests",
            dependencies: ["ExportArchive"],
            path: "Tests/ExportArchiveTests"),
        .testTarget(
            name: "ChatExportUITests",
            dependencies: [
                "ChatExportUI",
                .product(name: "SharedCore", package: "SharedCore"),
                .product(name: "TelegramContext", package: "TelegramContext"),
                .product(name: "InputDataUI", package: "InputDataUI"),
                .product(name: "LoomCore", package: "Loom"),
                .product(name: "rnoise", package: "rnoise"),
            ],
            path: "Tests/ChatExportUITests"),
    ]
)
