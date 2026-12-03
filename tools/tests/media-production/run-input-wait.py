import os
from pathlib import Path
import subprocess
import tempfile

root = Path(__file__).resolve().parents[3]
source = (root / 'packages/MediaDecodeXPC/Sources/MediaDecodeServer/MediaDecodeService.swift').read_text()
reader = source[source.index('private final class MediaDecodeInputReader'):source.index('private final class MediaDecodeSession')]
with tempfile.TemporaryDirectory(prefix='media-input-wait-') as directory:
    directory = Path(directory)
    (directory / 'Tests').mkdir()
    (directory / 'Package.swift').write_text('// swift-tools-version:5.9\nimport PackageDescription\nlet package = Package(name: "MediaInputWait", platforms: [.macOS(.v10_13)], targets: [.testTarget(name: "Tests", path: "Tests")])\n')
    (directory / 'Tests/Tests.swift').write_text('''import XCTest
import Foundation
protocol MediaDecodeInputXPC {
    func read(_ offset: Int64, count: Int32, reply: @escaping (Data?) -> Void)
}
final class MediaDecodeWatchdog {
    static let shared = MediaDecodeWatchdog()
    func suspend(marker: UnsafeMutableRawPointer) {}
    func resume(marker: UnsafeMutableRawPointer) {}
}
final class Input: MediaDecodeInputXPC {
    var handler: (Int64, Int32, @escaping (Data?) -> Void) -> Void = { _, _, _ in }
    func read(_ offset: Int64, count: Int32, reply: @escaping (Data?) -> Void) { handler(offset, count, reply) }
}
''' + reader + Path(__file__).with_name('InputWaitTests.swift').read_text())
    env = dict(os.environ, CLANG_MODULE_CACHE_PATH='/tmp/media-clang-cache', SWIFTPM_MODULECACHE_OVERRIDE='/tmp/media-swift-cache')
    raise SystemExit(subprocess.run(['swift', 'test', '--build-system', 'native', '--package-path', str(directory), '--disable-sandbox', '--jobs', '4'], env=env).returncode)
