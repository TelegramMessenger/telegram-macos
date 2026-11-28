// swift-tools-version:5.5

import PackageDescription

let deps: [(String, String)] = [
    ("AppAnalytics", "../AppAnalytics"),
    ("SharedCore", "../SharedCore"),
    ("TelegramTheme", "../TelegramTheme"),
    ("TelegramContext", "../TelegramContext"),
    ("TelegramUtils", "../TelegramUtils"),
    ("TelegramMedia", "../TelegramMedia"),
    ("TelegramMediaUtils", "../TelegramMediaUtils"),
    ("TGVideoCameraMovie", "../TGVideoCameraMovie"),
]

let package = Package(
    name: "MediaRecorderUI",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "MediaRecorderUI", targets: ["MediaRecorderUI"]),
    ],
    dependencies: [
    ] + deps.map { .package(name: $0.0, path: $0.1) },
    targets: [
        .target(
            name: "MediaRecorderUI",
            dependencies: [
            ] + deps.map { .product(name: $0.0, package: $0.0, condition: nil) },
            path: "Sources/MediaRecorderUI"),
    ]
)
