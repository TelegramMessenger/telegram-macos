// swift-tools-version:5.5

import PackageDescription

let deps: [(String, String)] = [
    ("SharedCore", "../SharedCore"),
    ("LiveCaptions", "../LiveCaptions"),
    ("OnDeviceSpeech", "../OnDeviceSpeech"),
]

let package = Package(
    name: "CallCaptions",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "CallCaptions", targets: ["CallCaptions"]),
    ],
    dependencies: [
    ] + deps.map { .package(name: $0.0, path: $0.1) },
    targets: [
        .target(
            name: "CallCaptions",
            dependencies: [
            ] + deps.map { .product(name: $0.0, package: $0.0, condition: nil) },
            path: "Sources/CallCaptions"),
    ]
)
