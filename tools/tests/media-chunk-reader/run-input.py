from pathlib import Path
import os
import subprocess
import tempfile

repo = Path(__file__).resolve().parents[3]
source = (repo / 'packages/TelegramMedia/Sources/IsolatedChunkMediaInput.swift').read_text().replace('import Postbox\n', '')
fixtures = (repo / 'tools/tests/media-production/InputFixtures.swift').read_text()
tests = (repo / 'tools/tests/media-production/InputTests.swift').read_text()
tests = tests[:tests.index('    func testChangedFileWithRestoredModificationTimeHasNewIdentity')] + tests[tests.index('    func testNetworkInterruptionLongerThanSevenSecondsResumesThePendingRange'):tests.index('    func testKnownDirectResourceSizeStartsRangeInputWithoutWaitingForWholeFile')] + '}\n'
tests = tests.replace('IsolatedMediaResourceInput', 'IsolatedChunkMediaInput')
tests = tests.replace('IsolatedChunkMediaInput(postbox: postbox, reference: MediaResourceReference(resource: MediaResource(id: MediaResourceId(stringRepresentation: "test"))), size: size, location: .other, contentType: .other, fetchAutomatically: false)', 'IsolatedChunkMediaInput(mediaBox: postbox.mediaBox, resource: MediaResource(id: MediaResourceId(stringRepresentation: "test")), size: size)')
with tempfile.TemporaryDirectory(prefix='media-chunk-input-') as directory:
    root = Path(directory)
    (root / 'Sources').mkdir()
    (root / 'Tests').mkdir()
    media = repo / 'packages/MediaDecodeXPC'
    signal = repo / 'submodules/telegram-ios/submodules/SSignalKit'
    (root / 'Package.swift').write_text(f'// swift-tools-version:5.9\nimport PackageDescription\nlet package = Package(name: "MediaInput", platforms: [.macOS(.v10_13)], dependencies: [.package(path: "{media}"), .package(path: "{signal}")], targets: [.target(name: "MediaInput", dependencies: [.product(name: "MediaDecodeXPC", package: "MediaDecodeXPC"), .product(name: "SwiftSignalKit", package: "SSignalKit")], path: "Sources"), .testTarget(name: "Tests", dependencies: ["MediaInput"], path: "Tests")])\n')
    (root / 'Sources/Input.swift').write_text(source + '\nenum IsolatedMediaFileInput { static let maximumRead = 512 * 1024 }\n')
    (root / 'Sources/Fixtures.swift').write_text(fixtures)
    (root / 'Tests/InputTests.swift').write_text(tests)
    env = dict(os.environ, CLANG_MODULE_CACHE_PATH='/tmp/media-clang-cache', SWIFTPM_MODULECACHE_OVERRIDE='/tmp/media-swift-cache')
    result = subprocess.run(['swift', 'test', '--build-system', 'native', '--package-path', str(root), '--disable-sandbox', '--jobs', '4'], env=env)
    raise SystemExit(result.returncode)
