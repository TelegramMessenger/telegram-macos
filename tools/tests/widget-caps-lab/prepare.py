from pathlib import Path

root = Path(__file__).resolve().parents[3]
stage = root / '.build/widget-caps-lab'
stage.mkdir(parents=True, exist_ok=True)
for name, path in {
    'Core': root / 'packages/ModelPreviewUI/Sources/ModelPreviewCore',
    'Import': root / 'packages/ModelPreviewUI/Sources/ModelPreviewImport',
    'WidgetServiceMain': root / 'Telegram-Mac/WidgetService',
    'ModelServiceMain': root / 'Telegram-Mac/ModelPreviewService',
}.items():
    link = stage / name
    if not link.exists():
        link.symlink_to(path, target_is_directory=True)
lab = stage / 'Lab'
if lab.is_symlink():
    lab.unlink()
lab.mkdir(exist_ok=True)
for source in list((root / 'tools/tests/widget-caps-lab/Sources').glob('*.swift')) + [root / 'packages/ModelPreviewUI/Sources/ModelPreviewUI/ModelPreviewStore.swift']:
    link = lab / source.name
    if not link.exists():
        link.symlink_to(source)
manifest = '''// swift-tools-version:5.5
import PackageDescription
let package = Package(name: "WidgetCapsLab", platforms: [.macOS(.v10_13)], dependencies: [
    .package(name: "WidgetService", path: "ROOT/packages/WidgetService"),
    .package(name: "WidgetEngineXPC", path: "ROOT/packages/WidgetEngineXPC"),
    .package(name: "WidgetRenderXPC", path: "ROOT/packages/WidgetRenderXPC"),
    .package(name: "WidgetSandbox", path: "ROOT/third-party/widget-sandbox"),
    .package(name: "twidget", path: "ROOT/third-party/twidget")
], targets: [
    .target(name: "ModelPreviewCore", path: "Core"),
    .target(name: "ModelPreviewImport", dependencies: ["ModelPreviewCore"], path: "Import"),
    .executableTarget(name: "WidgetService", dependencies: [.product(name: "WidgetServiceServer", package: "WidgetService")], path: "WidgetServiceMain", exclude: ["Info.plist", "WidgetService.entitlements"]),
    .executableTarget(name: "ModelPreviewService", dependencies: ["ModelPreviewImport"], path: "ModelServiceMain", exclude: ["Info.plist", "ModelPreviewService.entitlements"]),
    .executableTarget(name: "WidgetCapsLab", dependencies: [
        "ModelPreviewCore", "ModelPreviewImport",
        .product(name: "WidgetSandbox", package: "WidgetSandbox"),
        .product(name: "WidgetSandboxNova", package: "WidgetSandbox"),
        .product(name: "WidgetEngineXPC", package: "WidgetEngineXPC"),
        .product(name: "WidgetEngineServer", package: "WidgetEngineXPC"),
        .product(name: "WidgetRenderXPC", package: "WidgetRenderXPC"),
        .product(name: "TwidgetRenderer", package: "twidget")
    ], path: "Lab")
])
'''
(stage / 'Package.swift').write_text(manifest.replace('ROOT', str(root)))
print(stage)
