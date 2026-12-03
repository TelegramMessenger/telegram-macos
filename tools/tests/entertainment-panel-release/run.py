import argparse
from pathlib import Path
import subprocess

root = Path(__file__).resolve().parents[3]
parser = argparse.ArgumentParser()
parser.add_argument('--scratch', type=Path, required=True)
parser.add_argument('--signal-kit', type=Path, default=root / 'submodules/telegram-ios/submodules/SSignalKit')
args = parser.parse_args()
if not (args.signal_kit / 'Package.swift').exists():
    parser.error('SSignalKit is missing; pass --signal-kit pointing to an initialized checkout')
package = args.scratch.resolve() / 'PanelLifecycle'
sources = package / 'Sources/PanelLifecycle'
tests = package / 'Tests/PanelLifecycleTests'
sources.mkdir(parents=True, exist_ok=True)
tests.mkdir(parents=True, exist_ok=True)
entertainment = root / 'packages/EntertainmentUI/Sources/EntertainmentUI'
for name in ['EmojiesDataLifecycle.swift', 'PanelDataRelease.swift', 'PanelLayerWindow.swift', 'PanelWindowPlanner.swift', 'ReactionPickerReveal.swift']:
    link = sources / name
    if link.is_symlink() or link.exists():
        link.unlink()
    link.symlink_to(entertainment / name)
for name in ['PanelLifecycleTests.swift', 'ReactionPickerRevealTests.swift']:
    test_link = tests / name
    if test_link.is_symlink() or test_link.exists():
        test_link.unlink()
    test_link.symlink_to(Path(__file__).resolve().with_name(name))
(tests / 'Paths.swift').write_text('let entertainmentSourcesPath = %s\n' % ('"' + str(entertainment) + '/"'))
(package / 'Package.swift').write_text('''// swift-tools-version:5.5
import PackageDescription

let package = Package(
    name: "PanelLifecycle",
    platforms: [.macOS(.v10_13)],
    dependencies: [
        .package(name: "SSignalKit", path: "%s"),
    ],
    targets: [
        .target(name: "PanelLifecycle", dependencies: [.product(name: "SwiftSignalKit", package: "SSignalKit")]),
        .testTarget(name: "PanelLifecycleTests", dependencies: ["PanelLifecycle", .product(name: "SwiftSignalKit", package: "SSignalKit")]),
    ]
)
''' % args.signal_kit.resolve())
raise SystemExit(subprocess.run(['swift', 'test', '--package-path', str(package)]).returncode)
