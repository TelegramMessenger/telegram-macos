import argparse
import json
from pathlib import Path
import subprocess
import tempfile

root = Path(__file__).resolve().parents[3]
base = root / 'packages/WebAppUI/Sources/WebAppUI'
parser = argparse.ArgumentParser()
parser.add_argument('--controller', type=Path, default=base / 'WebpageModalLoomLibrary.swift')
parser.add_argument('--filter')
parser.add_argument('--action', type=Path, default=base / 'BrowserLocationAction.swift')
args = parser.parse_args()
source = args.action.read_text()
source = '\n'.join(line for line in source.splitlines() if not line.startswith('import '))
controller = args.controller.read_text()
def block(source, marker):
    start = source.index(marker); end = source.index('{', start) + 1; depth = 1
    while depth:
        depth += (source[end] == '{') - (source[end] == '}'); end += 1
    return source[start:end].replace('public ', '').replace('fileprivate ', '').replace('private func ', 'func ')
permissions = (base / 'WebAppPermissionsState.swift').read_text()
fixture = Path(__file__).with_name('BrowserLocationTests.swift').read_text()
markdown = (root / 'packages/LoomNative/Sources/LoomNative/Presentation/Markdown.swift').read_text().replace('import ColorPalette\n', '')
extensions = (root / 'packages/LoomNative/Sources/LoomNative/Support/AppKitExtensions.swift').read_text()
bold = extensions[extensions.index('public extension NSAttributedString {\n    func detectBold('):extensions.index('    func removeWhitespaceFromQuoteAttribute()')].replace('string.nsstring', '(string as NSString)') + '}\n'
fixture = fixture.replace('__MARKDOWN__', markdown).replace('__BOLD__', bold)
fixture = fixture.replace('__SOURCE__', source)
fixture = fixture.replace('__PERMISSIONS__', block(permissions, 'public struct WebAppPermissionsState:'))
fixture = fixture.replace('__METHODS__', '\n'.join(block(controller, marker) for marker in ['    private func openLocationSettings()', '    private func checkLocation()', '    private func requestLocation()', '    func cancelPendingPageActions()', '    private func handleWindowChange(']))
def submodule_path(relative):
    path = root / relative
    if path.exists():
        return path
    common = Path(subprocess.check_output(['git', '-C', str(root), 'rev-parse', '--git-common-dir'], text=True).strip())
    if not common.is_absolute():
        common = (root / common).resolve()
    return common.parent / relative
with tempfile.TemporaryDirectory(prefix='browser-location-') as directory:
    directory = Path(directory)
    dependency = json.dumps(str(submodule_path('submodules/telegram-ios/submodules/SSignalKit')))
    (directory / 'Package.swift').write_text('''// swift-tools-version:5.9
import PackageDescription
let package = Package(name: "BrowserLocation", platforms: [.macOS(.v10_13)], dependencies: [.package(path: ''' + dependency + ''')], targets: [.testTarget(name: "BrowserLocationTests", dependencies: [.product(name: "SwiftSignalKit", package: "SSignalKit")], path: "Tests")])
''')
    (directory / 'Tests').mkdir()
    (directory / 'Tests/BrowserLocationTests.swift').write_text(fixture)
    command = ['swift', 'test', '--package-path', str(directory), '--disable-sandbox', '--build-system', 'native', '--jobs', '4']
    if args.filter:
        command += ['--filter', args.filter]
    raise SystemExit(subprocess.run(command).returncode)
