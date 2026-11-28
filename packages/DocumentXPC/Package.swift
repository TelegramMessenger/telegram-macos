// swift-tools-version:5.5
import PackageDescription

let package = Package(
    name: "DocumentXPC",
    platforms: [.macOS(.v10_13)],
    products: [
        .library(name: "DocumentXPC", targets: ["DocumentXPC"]),
        .library(name: "DocumentServer", targets: ["DocumentServer"]),
    ],
    dependencies: [
        .package(name: "BoundedInflate", path: "../BoundedInflate"),
        .package(name: "Svg", path: "../Svg"),
        .package(name: "SwiftMath", path: "../SwiftMath"),
        .package(name: "OCR", path: "../OCR"),
        .package(name: "TGPassportMRZ", path: "../TGPassportMRZ"),
        .package(name: "libphonenumber", path: "../../submodules/telegram-ios/submodules/libphonenumber"),
    ],
    targets: [
        .target(name: "DocumentXPC", dependencies: ["DocumentNative"], linkerSettings: [.linkedFramework("AppKit"), .linkedFramework("IOSurface"), .linkedLibrary("sqlite3")]),
        .target(name: "DocumentNative"),
        .target(name: "DocumentServer", dependencies: ["DocumentXPC", "DocumentNative", "Svg", "SwiftMath", "OCR", "TGPassportMRZ", "libphonenumber", .product(name: "BoundedInflateNative", package: "BoundedInflate")], linkerSettings: [.linkedFramework("PDFKit"), .linkedFramework("Vision"), .linkedFramework("CoreVideo"), .linkedFramework("Security"), .linkedFramework("Contacts"), .linkedFramework("Accelerate")]),
        .testTarget(name: "DocumentXPCTests", dependencies: ["DocumentXPC", "DocumentServer", "libphonenumber", "OCR"]),
    ]
)
