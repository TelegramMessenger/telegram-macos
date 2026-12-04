from pathlib import Path
import json
import subprocess
import tempfile

root = Path(__file__).resolve().parents[3]
chat_ui = root / 'packages/ChatUI/Sources/ChatUI'


def strip_imports(source):
    return '\n'.join(line for line in source.splitlines() if not line.startswith('import '))


search_state = strip_imports((chat_ui / 'ChatSearchState.swift').read_text())
search_controller = strip_imports((chat_ui / 'ChatSearchController.swift').read_text())
fixture = Path(__file__).with_name('LateResult.swift').read_text()
fixture = fixture.replace('__LOOM_DIR__', json.dumps(str(chat_ui / 'Loom')))

with tempfile.TemporaryDirectory(prefix='chat-search-integration-') as directory:
    directory = Path(directory)
    ssignal = json.dumps(str(root / 'submodules/telegram-ios/submodules/SSignalKit'))
    loom = json.dumps(str(root / 'packages/Loom'))
    loom_telegram = json.dumps(str(root / 'packages/LoomTelegram'))
    (directory / 'Package.swift').write_text('''// swift-tools-version:5.9
import PackageDescription
let package = Package(
    name: "ChatSearchIntegration",
    platforms: [.macOS(.v12)],
    dependencies: [
        .package(path: ''' + ssignal + '''),
        .package(path: ''' + loom + '''),
        .package(path: ''' + loom_telegram + '''),
    ],
    targets: [
        .testTarget(
            name: "ChatSearchIntegrationTests",
            dependencies: [
                .product(name: "SwiftSignalKit", package: "SSignalKit"),
                .product(name: "LoomCore", package: "Loom"),
                .product(name: "LoomCompiler", package: "Loom"),
                .product(name: "LoomTelegram", package: "LoomTelegram"),
            ],
            path: "Tests"
        ),
    ]
)
''')
    tests = directory / 'Tests'
    tests.mkdir()
    (tests / 'ChatSearchState.swift').write_text('import Foundation\nimport SwiftSignalKit\n\n' + search_state + '\n')
    (tests / 'ChatSearchController.swift').write_text('import Cocoa\nimport LoomTelegram\nimport SwiftSignalKit\n\n' + search_controller + '\n')
    (tests / 'LateResult.swift').write_text(fixture)
    raise SystemExit(subprocess.run(['swift', 'test', '--package-path', str(directory), '--disable-sandbox', '--jobs', '4']).returncode)
