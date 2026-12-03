import os
from pathlib import Path
import subprocess
import sys

root = Path(__file__).resolve().parents[3]
arguments = sys.argv[1:]
revision = None
if '--baseline' in arguments:
    index = arguments.index('--baseline')
    revision = subprocess.check_output(['git', 'rev-parse', '--verify', arguments[index + 1] + '^{commit}'], cwd=root, text=True).strip()
    del arguments[index:index + 2]
lab = root / '.build' / ('model-preview-baseline-' + revision[:12] if revision else 'model-preview-tests')
lab.mkdir(parents=True, exist_ok=True)
for name, path in {
    'Core': 'packages/ModelPreviewUI/Sources/ModelPreviewCore',
    'Import': 'packages/ModelPreviewUI/Sources/ModelPreviewImport',
    'Tests': 'packages/ModelPreviewUI/Tests/ModelPreviewCoreTests',
}.items():
    destination = lab / name
    if revision:
        destination.mkdir(parents=True, exist_ok=True)
        files = subprocess.check_output(['git', 'ls-tree', '-r', '--name-only', revision, path], cwd=root, text=True).splitlines()
        for source in files:
            target = destination / Path(source).relative_to(path)
            target.parent.mkdir(parents=True, exist_ok=True)
            target.write_bytes(subprocess.check_output(['git', 'show', revision + ':' + source], cwd=root))
    elif not destination.exists():
        destination.symlink_to(root / path, target_is_directory=True)
ui_targets = ''
if not revision:
    ui = lab / 'UI'
    ui.mkdir(exist_ok=True)
    store = ui / 'ModelPreviewStore.swift'
    if not store.exists():
        store.symlink_to(root / 'packages/ModelPreviewUI/Sources/ModelPreviewUI/ModelPreviewStore.swift')
    ui_tests = lab / 'UITests'
    if not ui_tests.exists():
        ui_tests.symlink_to(root / 'packages/ModelPreviewUI/Tests/ModelPreviewUITests', target_is_directory=True)
    ui_targets = '.target(name: "ModelPreviewUI", dependencies: ["ModelPreviewCore"], path: "UI"),\n    .testTarget(name: "ModelPreviewUITests", dependencies: ["ModelPreviewCore", "ModelPreviewUI"], path: "UITests"),'
(lab / 'Package.swift').write_text('''// swift-tools-version:5.5
import PackageDescription
let package = Package(name: "ModelPreviewLab", platforms: [.macOS(.v10_13)], targets: [
    .target(name: "ModelPreviewCore", path: "Core"),
    .target(name: "ModelPreviewImport", dependencies: ["ModelPreviewCore"], path: "Import"),
    UI_TARGETS
    .testTarget(name: "ModelPreviewCoreTests", dependencies: ["ModelPreviewCore", "ModelPreviewImport"], path: "Tests")
])
'''.replace('UI_TARGETS', ui_targets))
env = dict(os.environ, CLANG_MODULE_CACHE_PATH=str(root / '.build/clang-cache'), SWIFTPM_MODULECACHE_OVERRIDE=str(root / '.build/clang-cache'))
raise SystemExit(subprocess.call(['swift', 'test', '--package-path', str(lab), '--cache-path', str(root / '.build/swift-cache'), '--disable-sandbox'] + arguments, env=env))
