// swift-tools-version:6.0

import PackageDescription

let servicesPackage = ""
let hasWalletEngine = false

let nativeLibrary = Context.environment["CLIENT_NATIVE_LIBRARY"] ?? Context.packageDirectory + "/native/target/release"

let portable: [SwiftSetting] = [
    .swiftLanguageMode(.v5),
    .unsafeFlags(["-Xfrontend", "-import-module", "-Xfrontend", "PortableFoundation", "-suppress-warnings"]),
    .unsafeFlags(["-Xfrontend", "-sil-verify-none"], .when(platforms: [.windows], configuration: .release)),
    .unsafeFlags(["-Xfrontend", "-disable-incremental-imports"], .when(platforms: [.linux, .windows, .android], configuration: .debug)),
]

let api: [SwiftSetting] = [
    .define("TELEGRAM_NEWS_FEED_API"),
    .define("TELEGRAM_BOT_PROFILE_WIDGET_API"),
    .define("TELEGRAM_AGENT_API"),
    .define("TELEGRAM_PAGE_BLOCK_GROUP_API"),
]

let commonCrypto = Target.Dependency.target(name: "CommonCrypto", condition: .when(platforms: [.windows, .linux, .android]))

func module(_ name: String, _ dependencies: [Target.Dependency] = [], resources: [Resource] = [], settings: [SwiftSetting] = []) -> Target {
    return .target(name: name, dependencies: dependencies + ["PortableFoundation"], path: "Sources/\(name)", resources: resources, swiftSettings: portable + settings)
}

let targets: [Target] = [
    .target(name: "PortablePOSIX", path: "Sources/PortablePOSIX", publicHeadersPath: "include", linkerSettings: [.linkedLibrary("bcrypt", .when(platforms: [.windows])), .linkedLibrary("ntdll", .when(platforms: [.windows]))]),
    .target(name: "ClientNative", path: "Sources/ClientNative", publicHeadersPath: "include", linkerSettings: [
        .unsafeFlags(["-L\(nativeLibrary)"]),
        .linkedLibrary("client_native"),
        .linkedLibrary("asound", .when(platforms: [.linux])),
        .linkedLibrary("aaudio", .when(platforms: [.android])),
        .linkedLibrary("log", .when(platforms: [.android])),
        .linkedLibrary("ole32", .when(platforms: [.windows])),
        .linkedLibrary("propsys", .when(platforms: [.windows])),
        .linkedFramework("AudioToolbox", .when(platforms: [.macOS])),
        .linkedFramework("CoreAudio", .when(platforms: [.macOS])),
        .linkedFramework("Security", .when(platforms: [.macOS])),
        .linkedLibrary("ws2_32", .when(platforms: [.windows])),
        .linkedLibrary("userenv", .when(platforms: [.windows])),
        .linkedLibrary("ntdll", .when(platforms: [.windows])),
        .linkedLibrary("bcrypt", .when(platforms: [.windows])),
        .linkedLibrary("advapi32", .when(platforms: [.windows])),
    ]),
    .target(name: "CommonCrypto", dependencies: ["ClientNative"], path: "Sources/CommonCrypto", publicHeadersPath: "include"),
    .target(name: "MTProtoEngineFFI", dependencies: ["ClientNative"], path: "Sources/MTProtoEngineFFI", publicHeadersPath: "include"),
    .target(name: "MurMurHashC", path: "Sources/MurMurHashC", publicHeadersPath: "include"),
    .target(
        name: "sqlcipher",
        dependencies: [commonCrypto],
        path: "Sources/sqlcipher",
        publicHeadersPath: "PublicHeaders",
        cSettings: [
            .headerSearchPath("PublicHeaders"),
            .define("SQLITE_HAS_CODEC", to: "1"),
            .define("SQLCIPHER_CRYPTO_CC", to: "1"),
            .define("SQLITE_EXTRA_INIT", to: "sqlcipher_extra_init"),
            .define("SQLITE_EXTRA_SHUTDOWN", to: "sqlcipher_extra_shutdown"),
            .define("SQLITE_THREADSAFE", to: "1"),
            .define("SQLITE_TEMP_STORE", to: "2"),
            .define("SQLITE_ENABLE_FTS5", to: "1"),
            .define("HAVE_USLEEP", to: "1", .when(platforms: [.linux, .macOS, .android])),
            .define("SQLITE_DEFAULT_MEMSTATUS", to: "0"),
            .define("SQLITE_OMIT_LOAD_EXTENSION", to: "1"),
            .define("SQLITE_OMIT_DECLTYPE", to: "1"),
            .define("SQLITE_OMIT_PROGRESS_CALLBACK", to: "1"),
            .define("SQLITE_OMIT_DEPRECATED", to: "1"),
            .define("NDEBUG", to: "1"),
            .define("SQLITE_MAX_MMAP_SIZE", to: "0"),
            .unsafeFlags(["-O2", "-w"]),
        ]
    ),
    .target(
        name: "LeanMimalloc",
        path: "Sources/LeanMimalloc",
        sources: ["lean_static.cpp"],
        publicHeadersPath: "public",
        cxxSettings: [
            .headerSearchPath("include"),
            .define("MI_SECURE", to: "0"),
            .define("MI_WIN_NOREDIRECT"),
            .define("_CRT_SECURE_NO_WARNINGS"),
            .define("_ALLOW_COMPILER_AND_STL_VERSION_MISMATCH", .when(platforms: [.windows])),
            .unsafeFlags(["-O3", "-DNDEBUG", "-w"]),
        ],
        linkerSettings: ["psapi", "shell32", "user32"].map { .linkedLibrary($0, .when(platforms: [.windows])) }
    ),
    .target(
        name: "LeanRuntime",
        dependencies: ["LeanMimalloc"],
        path: "Sources/LeanRuntime",
        exclude: ["runtime/CMakeLists.txt", "runtime/uv", "runtime/libuv.cpp", "runtime/process.cpp", "runtime/openssl.cpp"],
        sources: ["runtime"],
        publicHeadersPath: "include",
        cxxSettings: [
            .headerSearchPath("."),
            .headerSearchPath("../LeanMimalloc/src"),
            .headerSearchPath("../LeanMimalloc/include"),
            .define("LEAN_WIN_STACK_SIZE", to: "1048576", .when(platforms: [.windows])),
            .define("LEAN_MULTI_THREAD"),
            .define("__CLANG__"),
            .define("MI_SECURE", to: "0"),
            .define("LEAN_WINDOWS", .when(platforms: [.windows])),
            .define("NOMINMAX", .when(platforms: [.windows])),
            .define("WIN32_LEAN_AND_MEAN", .when(platforms: [.windows])),
            .define("_CRT_SECURE_NO_WARNINGS", .when(platforms: [.windows])),
            .define("_ALLOW_COMPILER_AND_STL_VERSION_MISMATCH", .when(platforms: [.windows])),
            .unsafeFlags(["-O3", "-DNDEBUG", "-ffp-contract=off", "-w"]),
        ]
    ),
    .target(name: "LeanHost", dependencies: ["LeanRuntime"], path: "Sources/LeanHost", publicHeadersPath: "include"),
    .target(
        name: "LeanSyncCoreC",
        dependencies: ["LeanHost"],
        path: "Sources/LeanSyncCoreC",
        sources: ["src"],
        publicHeadersPath: "include",
        cSettings: [
            .headerSearchPath("include"),
            .unsafeFlags(["-O1", "-DNDEBUG", "-ffp-contract=off", "-w"]),
        ]
    ),
    .target(name: "PortableFoundation", dependencies: ["PortablePOSIX"], path: "Sources/PortableFoundation", swiftSettings: [.swiftLanguageMode(.v5)]),
    module("SwiftSignalKit"),
    module("CryptoUtils", ["ClientNative"]),
    module("EncryptionProvider"),
    module("Crc32", ["ClientNative"]),
    module("StringTransliteration"),
    module("NetworkLogging", ["NetworkPrimitives"]),
    module("DarwinDirStat"),
    module("Reachability", ["SwiftSignalKit"]),
    module("MurMurHash32", ["MurMurHashC"]),
    module("WebProxyTransport", ["ClientNative", commonCrypto]),
    module("NetworkPrimitives", ["ClientNative", commonCrypto, "CryptoUtils", "EncryptionProvider", .product(name: "PlatformServices", package: "PlatformServices")]),
    module("ManagedFile", ["SwiftSignalKit"]),
    module("RangeSet"),
    module("Emoji"),
    module("MediaPreuploadRegistry", ["SwiftSignalKit"]),
    module("SimBindRules"),
    module("RichTextEditorCore"),
    module("FlatBuffers"),
    module("FlatSerialization", ["FlatBuffers"]),
    module("Postbox", ["MurMurHash32", "SwiftSignalKit", "ManagedFile", "RangeSet", "sqlcipher", "StringTransliteration", "DarwinDirStat", "CryptoUtils", "Crc32", "LeanSyncCoreC", .product(name: "PlatformServices", package: "PlatformServices")]),
    module("TelegramApi"),
    module("TelegramCore", [
        "Postbox", "SwiftSignalKit", "NetworkPrimitives", "WebProxyTransport", "TelegramApi", "CryptoUtils", "NetworkLogging", "DarwinDirStat",
        "Reachability", "Emoji", "FlatBuffers", "FlatSerialization", "EncryptionProvider", "MediaPreuploadRegistry", "SimBindRules", "LeanSyncCoreC", .product(name: "PlatformServices", package: "PlatformServices"),
    ], settings: api),
    module("PortableCrypto", ["ClientNative", commonCrypto]),
    module("PasscodeCore", ["PortableCrypto", commonCrypto, "SwiftSignalKit", .product(name: "PlatformServices", package: "PlatformServices")]),
    module("PasscodeAccountManager", ["PasscodeCore", "TelegramCore"]),
    module("MTProtoRustEngineMapping"),
    module("MTProtoRustEngine", ["ClientNative", "TelegramCore", "SwiftSignalKit", "NetworkPrimitives", "MTProtoEngineFFI", "MTProtoRustEngineMapping", .product(name: "PlatformServices", package: "PlatformServices")]),
]

func suite(_ name: String, _ dependencies: [Target.Dependency], path: String? = nil) -> Target {
    return .testTarget(name: name, dependencies: dependencies + ["PortableFoundation"], path: path ?? "Sources/\(name)",
                       swiftSettings: portable + [.unsafeFlags(["-Xfrontend", "-disable-cross-import-overlays"], .when(platforms: [.macOS]))])
}

let suites: [Target] = [
    suite("PasscodeCoreTests", ["PasscodeCore", .product(name: "PlatformServices", package: "PlatformServices")]),
    suite("PortableCryptoTests", ["PortableCrypto"]),
    suite("EngineTests", ["EncryptionProvider", "MTProtoRustEngine", "NetworkPrimitives", "Postbox", "SwiftSignalKit", "TelegramApi", "TelegramCore", .product(name: "PlatformServices", package: "PlatformServices")], path: "Tests/EngineTests"),
]

let wallet: [Target] = !hasWalletEngine ? [] : [
    module("WalletContext", [
        "PasscodeCore", "PortableCrypto", "SwiftSignalKit", "TelegramCore", .product(name: "PlatformServices", package: "PlatformServices"),
        .product(name: "WalletBackupEnvelopes", package: "BoundedInflate"), .product(name: "WalletEngineFFI", package: "WalletEngine"),
    ]),
]

let walletSuites: [Target] = !hasWalletEngine ? [] : [
    suite("WalletContextTests", [
        "PasscodeCore", "SwiftSignalKit", "TelegramCore", "WalletContext", .product(name: "PlatformServices", package: "PlatformServices"),
        .product(name: "WalletEngineFFI", package: "WalletEngine"),
    ]),
]

let walletPackages: [Package.Dependency] = !hasWalletEngine ? [] : ["BoundedInflate", "WalletEngine"].map { .package(path: servicesPackage + "/../" + $0) }

let package = Package(
    name: "TelegramEngine",
    platforms: [.macOS(.v10_13)],
    products: (targets + wallet).map { .library(name: $0.name, targets: [$0.name]) },
    dependencies: [.package(path: servicesPackage)] + walletPackages,
    targets: targets + wallet + suites + walletSuites,
    cxxLanguageStandard: .cxx20
)
