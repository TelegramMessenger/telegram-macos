import argparse
import json
from pathlib import Path
import subprocess
import tempfile

root = Path(__file__).resolve().parents[3]
parser = argparse.ArgumentParser()
parser.add_argument('--source', type=Path, default=root / 'packages/PeerInfoUI/Sources/PeerInfoUI/PeerMediaController.swift')
args = parser.parse_args()
source = args.source.read_text()
section_source = (root / 'packages/TGUIKit/Sources/SectionViewController.swift').read_text()
gesture_start = source.index('    private enum TabSwipeAxis')
gesture_end = source.index('    private var mode:', gesture_start)
handler_start = source.index('    private func handleTabSwipe(')
handler_end = source.index('    private func prepareNeighborTabs(', handler_start)
section_gesture_start = section_source.index('    private enum Axis')
section_gesture_end = section_source.index('    private static let settleDuration', section_gesture_start)
section_start = section_source.index('    private func handleScroll(')
section_end = section_source.rindex('\n}')
visibility_start = source.index('    private(set) var isProfileBlockVisible')
visibility_end = source.index('     var hasSearch:', visibility_start)
empty_start = source.index('                if tabs.isEmpty, self.isProfileIntended')
empty_end = source.index('\n            }\n        }))', empty_start)
start = source.index('    private func toggle(with mode:')
end = source.index('    deinit {', start)
fixture = Path(__file__).with_name('PeerMediaTabTests.swift').read_text().replace(
    '__TOGGLE__', source[start:end]
).replace('__MEDIA_GESTURE__', source[gesture_start:gesture_end]).replace(
    '__MEDIA_HANDLER__', source[handler_start:handler_end]
).replace('__SECTION_GESTURE__', section_source[section_gesture_start:section_gesture_end]).replace(
    '__SECTION_HANDLER__', section_source[section_start:section_end]
).replace('__PROFILE_VISIBILITY__', source[visibility_start:visibility_end]).replace(
    '__EMPTY_PROFILE__', source[empty_start:empty_end]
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
