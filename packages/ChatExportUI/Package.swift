// swift-tools-version:5.9

import PackageDescription

#if !os(macOS)
let package = Package(name: "ChatExportUI", targets: [
    .target(name: "ChatExportUI", exclude: [
        "Loom", "ChatExportController.swift", "ChatExportHtmlWriter.swift", "ChatExportLoomScreens.swift",
        "ChatExportManager.swift", "ChatExportSelection.swift", "EncryptedExport.swift", "EncryptedExportSupport.swift",
        "ExportJsonWriter.swift", "RunningExport.swift", "Strings+ChatExportUI.swift",
    ], resources: [.copy("Templates")]),
    .testTarget(name: "ChatExportUITests", dependencies: ["ChatExportUI"], path: "Tests/ChatExportUITests/Overview"),
])
#else
let deps: [(String, String)] = [
    ("SharedCore", "../SharedCore"),
    ("ApiCredentials", "../ApiCredentials"),
    ("TelegramTheme", "../TelegramTheme"),
    ("TelegramContext", "../TelegramContext"),
    ("TelegramUtils", "../TelegramUtils"),
    ("InputDataUI", "../InputDataUI"),
    ("FeatureNavigation", "../FeatureNavigation"),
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
                .product(name: "LoomUI", package: "Loom")
            ] + deps.map { .product(name: $0.0, package: $0.0, condition: nil) },
            path: "Sources/ChatExportUI",
            exclude: ["Loom"],
            resources: [.copy("Templates")],
            plugins: [.plugin(name: "LoomScreensPlugin", package: "LoomTelegram")]),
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
            ],
            path: "Tests/ChatExportUITests"),
    ]
)
#endif
