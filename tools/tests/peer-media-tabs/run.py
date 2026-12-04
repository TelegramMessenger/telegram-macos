import json
from pathlib import Path
import subprocess
import tempfile

root = Path(__file__).resolve().parents[3]
section_source = (root / 'packages/TGUIKit/Sources/SectionViewController.swift').read_text()
section_gesture_start = section_source.index('    private enum Axis')
section_gesture_end = section_source.index('    private static let settleDuration', section_gesture_start)
section_select_start = section_source.index('    public func select(')
section_select_end = section_source.index('    public final func prewarmPage(', section_select_start)
section_start = section_source.index('    private func handleScroll(')
section_end = section_source.rindex('\n}')
fixture = Path(__file__).with_name('PeerMediaTabTests.swift').read_text().replace(
    '__SECTION_GESTURE__', section_source[section_gesture_start:section_gesture_end]
).replace(
    '__SECTION_HANDLER__', section_source[section_start:section_end]
).replace(
    '__SECTION_SELECT__', section_source[section_select_start:section_select_end]
)
with tempfile.TemporaryDirectory(prefix='peer-media-tabs-') as directory:
    directory = Path(directory)
    dependency = json.dumps(str(root / 'submodules/telegram-ios/submodules/SSignalKit'))
    (directory / 'Package.swift').write_text('''// swift-tools-version:5.9
import PackageDescription
let package = Package(name: "PeerMediaTabs", platforms: [.macOS(.v10_13)], dependencies: [.package(path: ''' + dependency + ''')], targets: [.testTarget(name: "PeerMediaTabTests", dependencies: [.product(name: "SwiftSignalKit", package: "SSignalKit")], path: "Tests")])
''')
    (directory / 'Tests').mkdir()
    (directory / 'Tests/PeerMediaTabTests.swift').write_text(fixture)
    raise SystemExit(subprocess.run(['swift', 'test', '--package-path', str(directory), '--disable-sandbox', '--jobs', '4']).returncode)
