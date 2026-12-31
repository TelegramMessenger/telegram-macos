// swift-tools-version:5.9

import PackageDescription

#if os(macOS)
let isPortable = Context.environment["LOOM_PORTABLE"] == "1"
#else
let isPortable = true
#endif

let library = Context.environment["LOOM_RUST_LIBRARY"] ?? Context.packageDirectory + "/../../rust/app/build"
let isInsideWindowLibrary = isPortable && !(Context.environment["TELEGRAM_ENGINE"] ?? "").isEmpty && Context.environment["TELEGRAM_RUST_STANDALONE"] != "1"
let link: [LinkerSetting] = [
    .unsafeFlags(["-L", library]),
    .unsafeFlags(["-Xlinker", "-rpath", "-Xlinker", library], .when(platforms: [.macOS], configuration: .debug)),
    .linkedLibrary("loom_bridge"),
] + ["ntdll", "userenv", "ws2_32", "dbghelp", "advapi32", "winmm"].map { .linkedLibrary($0, .when(platforms: [.windows])) }

let package = Package(
    name: "TelegramRust",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "TelegramRust", targets: ["TelegramRust"]),
    ],
    targets: [
        .systemLibrary(name: "CTelegramRust"),
        .target(name: "TelegramRust", dependencies: ["CTelegramRust"], linkerSettings: isInsideWindowLibrary ? [] : link),
    ]
)
