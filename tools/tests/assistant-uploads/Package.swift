// swift-tools-version:5.10
import PackageDescription

let package = Package(
    name: "AssistantUploadTests",
    platforms: [.macOS(.v14)],
    dependencies: [
        .package(path: "../../../tools/agent-harness/Packages/LocalAgent"),
        .package(path: "../../agent-harness")
    ],
    targets: [
        .testTarget(name: "AssistantUploadTests", dependencies: [
            .product(name: "LocalAgent", package: "LocalAgent"),
            .product(name: "HarnessCore", package: "agent-harness")
        ], path: "Tests")
    ]
)
