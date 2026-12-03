// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "MascotLab",
    platforms: [.macOS(.v14)],
    products: [.executable(name: "MascotLab", targets: ["MascotLab"])],
    targets: [
        .executableTarget(name: "MascotLab", resources: [.copy("Mascot.metal")]),
        .testTarget(name: "MascotLabTests", dependencies: ["MascotLab"])
    ]
)
