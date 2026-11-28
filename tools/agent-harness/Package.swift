// swift-tools-version:5.10
import PackageDescription

let package = Package(
    name: "AgentHarness",
    defaultLocalization: "en",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "agent-harness", targets: ["AgentHarness"]),
        .executable(name: "AgentHarnessApp", targets: ["AgentHarnessApp"]),
        .executable(name: "dictator", targets: ["DictatorTool"])
    ],
    dependencies: [
        .package(name: "TGUIKit", path: "../../packages/TGUIKit"),
        .package(name: "ColorPalette", path: "../../packages/ColorPalette"),
        .package(name: "NeuralActivityUI", path: "../../packages/NeuralActivityUI")
    ],
    targets: [
        .target(
            name: "HarnessObjC"
        ),
        .target(
            name: "HarnessCore",
            dependencies: ["HarnessObjC"],
            resources: [.process("Resources")],
            linkerSettings: [
                .linkedFramework("Virtualization"),
                .linkedFramework("Security")
            ]
        ),
        .executableTarget(
            name: "AgentHarness",
            dependencies: ["HarnessCore"]
        ),
        .target(
            name: "DictatorSetup"
        ),
        .executableTarget(
            name: "DictatorTool",
            dependencies: ["DictatorSetup"]
        ),
        .executableTarget(
            name: "AgentHarnessApp",
            dependencies: [
                "HarnessCore",
                "DictatorSetup",
                .product(name: "TGUIKit", package: "TGUIKit"),
                .product(name: "NeuralActivityUI", package: "NeuralActivityUI"),
                .product(name: "ColorPalette", package: "ColorPalette")
            ],
            resources: [.process("Resources")]
        ),
        .testTarget(
            name: "HarnessCoreTests",
            dependencies: ["HarnessCore", "DictatorSetup"]
        ),
        .testTarget(
            name: "AgentHarnessAppTests",
            dependencies: ["AgentHarnessApp", "HarnessCore", "DictatorSetup"]
        )
    ]
)
