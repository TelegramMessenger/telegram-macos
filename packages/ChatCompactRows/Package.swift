// swift-tools-version:5.9

import PackageDescription

let loom: Package.Dependency = .package(name: "Loom", path: "../Loom")
let platformServices: Target.Dependency = .product(name: "PlatformServices", package: "PlatformServices")
let textLayout: [Target.Dependency] = [.product(name: "LoomCore", package: "Loom"), .product(name: "LoomUI", package: "Loom"), platformServices]
let rules: [Target] = [
    .target(name: "RichMessageLayout", dependencies: [.product(name: "LoomApp", package: "Loom"), platformServices, .product(name: "TelegramRust", package: "TelegramRust")]),
    .testTarget(name: "RichMessageLayoutTests", dependencies: ["RichMessageLayout"] + textLayout),
    .target(name: "BubbleText", dependencies: ["ChatCompactRules"] + textLayout),
    .testTarget(name: "BubbleTextTests", dependencies: ["BubbleText"] + textLayout),
    .target(name: "ChatDrawnRules", dependencies: [platformServices]),
    .testTarget(name: "ChatDrawnRulesTests", dependencies: ["ChatDrawnRules", platformServices]),
    .target(name: "LinkProgressHit", dependencies: [platformServices]),
    .testTarget(name: "LinkProgressHitTests", dependencies: ["LinkProgressHit"]),
    .target(name: "ChatCompactRules", dependencies: [.product(name: "TelegramRust", package: "TelegramRust")]),
    .testTarget(name: "ChatCompactRulesTests", dependencies: ["ChatCompactRules"]),
    .target(name: "ReactionsLayout", dependencies: [
        .product(name: "LoomApp", package: "Loom"), .product(name: "LoomCore", package: "Loom"), .product(name: "LoomUI", package: "Loom"),
    ]),
    .testTarget(name: "ReactionsLayoutTests", dependencies: [
        "ReactionsLayout", .product(name: "LoomCompiler", package: "Loom"), .product(name: "LoomCore", package: "Loom"),
    ], linkerSettings: [.unsafeFlags(["-Xlinker", "/STACK:8388608"], .when(platforms: [.windows]))]),
]

let package = Package(
    name: "ChatCompactRows",
    platforms: [.macOS(.v10_13)],
    products: ["BubbleText", "ChatCompactRules", "ChatDrawnRules", "LinkProgressHit", "ReactionsLayout", "RichMessageLayout"].map { .library(name: $0, targets: [$0]) },
    dependencies: [loom, .package(path: "../PlatformServices"), .package(name: "TelegramRust", path: "../TelegramRust")],
    targets: rules
)
