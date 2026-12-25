// swift-tools-version:5.9
import PackageDescription

let package = Package(name: "SwiftTest", targets: [
    .binaryTarget(name: "NovaEngineFFI", path: "NovaEngineFFI.artifactbundle"),
    .executableTarget(name: "SwiftTest", dependencies: ["NovaEngineFFI"]),
])
