import argparse
import json
from pathlib import Path
import subprocess
import tempfile

root = Path(__file__).resolve().parents[3]
parser = argparse.ArgumentParser()
parser.add_argument('--source', type=Path, default=root / 'Telegram-Mac/updater/AppUpdateViewController.swift')
args = parser.parse_args()
source = args.source.read_text()

def section(text, start, end):
    offset = text.index(start)
    return text[offset:text.index(end, offset)]

fixture = Path(__file__).with_name('UpdaterSourceTests.swift').read_text()
for key, value in [
    ('__LOADING__', section(source, 'enum AppUpdateLoadingState : Equatable {', 'private let initialState')),
    ('__SHARED__', section(source, 'struct AppUpdateState : Equatable {', 'private let _id_update_app:') + section(source, 'private let initialState', 'private let updater = TelegramUpdater()')),
    ('__SOURCE__', section(source, 'enum UpdaterSource : Equatable {', 'private var updateFeedURL')),
    ('__RESET__', section(source, 'private var updaterSource: UpdaterSource? = nil', 'private func alternateUpdaterSource')),
]:
    value = value.replace('ProcessInfo.processInfo.environment["TG_DEBUG_UPDATES"]', '"1"')
    fixture = fixture.replace(key, value.replace('fileprivate ', '').replace('private ', ''))
with tempfile.TemporaryDirectory(prefix='updater-source-change-') as directory:
    directory = Path(directory)
    dependency = json.dumps(str(root / 'submodules/telegram-ios/submodules/SSignalKit'))
    (directory / 'Package.swift').write_text('// swift-tools-version:5.9\nimport PackageDescription\nlet package = Package(name: "UpdaterSource", platforms: [.macOS(.v10_13)], dependencies: [.package(path: '+dependency+')], targets: [.testTarget(name: "UpdaterSourceTests", dependencies: [.product(name: "SwiftSignalKit", package: "SSignalKit")], path: "Tests")])\n')
    (directory / 'Tests').mkdir()
    (directory / 'Tests/UpdaterSourceTests.swift').write_text(fixture)
    raise SystemExit(subprocess.run(['swift', 'test', '--package-path', str(directory), '--disable-sandbox', '--jobs', '4']).returncode)
