import os
from pathlib import Path
import subprocess
import tempfile

root = Path(__file__).resolve().parents[3]
source = (root / 'packages/LottiePlayer/Sources/LottiePlayer/LottiePlayer.swift').read_text()
webm = source[source.index('private final class WebmRenderer'):source.index('private final class LottieRenderer')]
search = webm if 'func renderWaiting' in webm else source[source.index('public extension RenderContainer'):source.index('private final class WebPRenderer')]
a = search.index('func renderWaiting')
b = search.index('{', a) + 1
depth = 1
while depth:
    depth += (search[b] == '{') - (search[b] == '}')
    b += 1
method = search[a:b]
with tempfile.TemporaryDirectory(prefix='media-webm-wait-') as directory:
    directory = Path(directory)
    (directory / 'Tests').mkdir()
    signal = root / 'submodules/telegram-ios/submodules/SSignalKit'
    (directory / 'Package.swift').write_text(f'// swift-tools-version:5.9\nimport PackageDescription\nlet package = Package(name: "WebmWait", platforms: [.macOS(.v10_13)], dependencies: [.package(path: "{signal}")], targets: [.testTarget(name: "Tests", dependencies: [.product(name: "SwiftSignalKit", package: "SSignalKit")], path: "Tests")])\n')
    (directory / 'Tests/Tests.swift').write_text('''import XCTest
import Foundation
import CoreFoundation
import SwiftSignalKit
final class RenderedFrame {}
final class WebmRenderer {
    let initialized = Date()
    let initializationFailed = Atomic(value: false)
    let detectedEndFrame = Atomic<Int32?>(value: nil)
    func render(at frame: Int32, frames: [RenderedFrame], previousFrame: RenderedFrame?) -> RenderedFrame? {
        Date().timeIntervalSince(initialized) >= 0.02 ? RenderedFrame() : nil
    }
''' + method + '''
}
final class WebmWaitTests: XCTestCase {
    func testBackgroundExportWaitsForItsAsynchronousFirstFrame() {
        let done = expectation(description: "export frame")
        DispatchQueue.global().async {
            let renderer = WebmRenderer()
            XCTAssertNotNil(renderer.renderWaiting(at: 0, timeout: 1))
            done.fulfill()
        }
        wait(for: [done], timeout: 2)
    }
    func testMainThreadNeverWaitsForService() {
        let renderer = WebmRenderer()
        let before = Date()
        XCTAssertNil(renderer.renderWaiting(at: 0, timeout: 1))
        XCTAssertLessThan(Date().timeIntervalSince(before), 0.01)
    }
    func testFailedOpenReturnsWithoutWaitingForDeadline() {
        let done = expectation(description: "failed export")
        DispatchQueue.global().async {
            let renderer = WebmRenderer()
            _ = renderer.initializationFailed.swap(true)
            let before = Date()
            XCTAssertNil(renderer.renderWaiting(at: 0, timeout: 1))
            XCTAssertLessThan(Date().timeIntervalSince(before), 0.01)
            done.fulfill()
        }
        wait(for: [done], timeout: 2)
    }
}
''')
    env = dict(os.environ, CLANG_MODULE_CACHE_PATH='/tmp/media-clang-cache', SWIFTPM_MODULECACHE_OVERRIDE='/tmp/media-swift-cache')
    raise SystemExit(subprocess.run(['swift', 'test', '--build-system', 'native', '--package-path', str(directory), '--disable-sandbox', '--jobs', '4'], env=env).returncode)
