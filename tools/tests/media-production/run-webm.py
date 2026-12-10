import os
from pathlib import Path
import subprocess
import tempfile

root = Path(__file__).resolve().parents[3]
source = (root / 'packages/LottiePlayer/Sources/LottiePlayer/LottiePlayer.swift').read_text()
start = source.index('            let holder = Atomic<WebmRenderer?>')
end = source.index('            _ = holder.swap(container)', start) + len('            _ = holder.swap(container)')
snippet = source[start:end]
with tempfile.TemporaryDirectory(prefix='media-webm-ready-') as directory:
    directory = Path(directory)
    (directory / 'Tests').mkdir()
    signal = root / 'submodules/telegram-ios/submodules/SSignalKit'
    (directory / 'Package.swift').write_text(f'// swift-tools-version:5.9\nimport PackageDescription\nlet package = Package(name: "WebmReady", platforms: [.macOS(.v10_13)], dependencies: [.package(path: "{signal}")], targets: [.testTarget(name: "Tests", dependencies: [.product(name: "SwiftSignalKit", package: "SSignalKit")], path: "Tests")])\n')
    (directory / 'Tests/Tests.swift').write_text('''import XCTest
import SwiftSignalKit
final class WebmRenderer {
    init(animation: Int, path: String, fileSupplyment: Int, ready: @escaping (Bool) -> Void) { ready(true) }
}
final class PlayerRenderer {
    let queue = Queue(name: "ready-test")
    var isInitializing = true
    let completed: (WebmRenderer?) -> Void
    init(completed: @escaping (WebmRenderer?) -> Void) { self.completed = completed }
    func completeInitialization(_ value: WebmRenderer?) { completed(value) }
    func start() {
        let runOnQueue = queue
        let animation = 0
        let path = "cached"
        let supplyment = 0
''' + snippet + '''
    }
}
final class WebmReadyTests: XCTestCase {
    func testSynchronousCacheHitRetainsRendererBeforeDelivery() {
        let completed = expectation(description: "ready")
        let player = PlayerRenderer { renderer in XCTAssertNotNil(renderer); completed.fulfill() }
        player.queue.async { player.start() }
        wait(for: [completed], timeout: 2)
        XCTAssertFalse(player.isInitializing)
    }
}
''')
    env = dict(os.environ, CLANG_MODULE_CACHE_PATH='/tmp/media-clang-cache', SWIFTPM_MODULECACHE_OVERRIDE='/tmp/media-swift-cache')
    raise SystemExit(subprocess.run(['swift', 'test', '--build-system', 'native', '--package-path', str(directory), '--disable-sandbox', '--jobs', '4'], env=env).returncode)
