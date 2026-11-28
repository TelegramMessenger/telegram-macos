import argparse
from pathlib import Path
import subprocess

root = Path(__file__).resolve().parents[3]
parser = argparse.ArgumentParser()
parser.add_argument('--scratch', type=Path, required=True)
args = parser.parse_args()
package = args.scratch.resolve() / 'PanelWindowing'
sources = package / 'Sources/PanelWindowing'
tests = package / 'Tests/PanelWindowingTests'
sources.mkdir(parents=True, exist_ok=True)
tests.mkdir(parents=True, exist_ok=True)
entertainment = root / 'packages/EntertainmentUI/Sources/EntertainmentUI'
for name in ['PanelLayerWindow.swift', 'PanelWindowPlanner.swift', 'PanelSearchState.swift']:
    link = sources / name
    if link.is_symlink() or link.exists():
        link.unlink()
    link.symlink_to(entertainment / name)
here = Path(__file__).resolve().parent
for name in ['PanelLayerWindowTests.swift', 'PanelWindowPlannerTests.swift', 'EmojiBlockGeometryTests.swift']:
    link = tests / name
    if link.is_symlink() or link.exists():
        link.unlink()
    link.symlink_to(here / name)
(tests / 'Paths.swift').write_text('let entertainmentSourcesPath = %s\n' % ('"' + str(entertainment) + '/"'))
(package / 'Package.swift').write_text('''// swift-tools-version:5.5
import PackageDescription

let package = Package(
    name: "PanelWindowing",
    platforms: [.macOS(.v10_13)],
    targets: [
        .target(name: "PanelWindowing"),
        .testTarget(name: "PanelWindowingTests", dependencies: ["PanelWindowing"]),
    ]
)
''')
raise SystemExit(subprocess.run(['swift', 'test', '--package-path', str(package)]).returncode)
