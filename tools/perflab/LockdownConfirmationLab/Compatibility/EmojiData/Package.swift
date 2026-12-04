// swift-tools-version:5.5
import PackageDescription

let package = Package(
    name: "EmojiData",
    platforms: [.macOS(.v12)],
    products: [.library(name: "EmojiData", targets: ["EmojiData"])],
    targets: [
        .target(
            name: "EmojiData",
            path: "Sources",
            linkerSettings: [.linkedFramework("CryptoKit")]),
    ]
)
