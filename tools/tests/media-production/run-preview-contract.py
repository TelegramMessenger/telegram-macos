import os
from pathlib import Path
import subprocess
import tempfile

root = Path(__file__).resolve().parents[3]
source = (root / 'packages/ChatHistoryModel/Sources/ChatHistoryModel/SenderController.swift').read_text()
scheduling = source.split('subscriber.putNext((media,container.caption))', 1)[1].split('    public static func fileAttributes', 1)[0]
scheduling = scheduling.split('        }', 1)[1].rsplit('    }', 1)[0]
with tempfile.TemporaryDirectory(prefix='media-preview-contract-') as directory:
    directory = Path(directory)
    (directory / 'Tests').mkdir()
    (directory / 'Package.swift').write_text('// swift-tools-version:5.9\nimport PackageDescription\nlet package = Package(name: "PreviewContract", platforms: [.macOS(.v10_13)], dependencies: [.package(path: "' + str(root / 'submodules/telegram-ios/submodules/SSignalKit') + '")], targets: [.testTarget(name: "Tests", dependencies: [.product(name: "SwiftSignalKit", package: "SSignalKit")], path: "Tests")])')
    (directory / 'Tests/Tests.swift').write_text('''import XCTest
import SwiftSignalKit
let resourcesQueue = Queue(name: "resources")
func generate(runQueue: Queue?) -> Signal<Int, NoError> {
    let signal = Signal<Int, NoError> { subscriber in
        subscriber.putNext(7)
        subscriber.putCompletion()
        return EmptyDisposable
    }
''' + scheduling + '''}
final class PreviewContractTests: XCTestCase {
    func testPhotoPreparationCompletesBeforeItsWorkerReturns() {
        let done = expectation(description: "worker")
        DispatchQueue.global().async {
            var generated: Int?
            _ = generate(runQueue: nil).start(next: { generated = $0 })
            XCTAssertEqual(generated, 7)
            done.fulfill()
        }
        wait(for: [done], timeout: 2)
    }
    func testExplicitQueueKeepsGenerationOffMain() {
        let done = expectation(description: "queued")
        _ = generate(runQueue: resourcesQueue).start(next: { value in
            XCTAssertFalse(Thread.isMainThread)
            XCTAssertEqual(value, 7)
            done.fulfill()
        })
        wait(for: [done], timeout: 2)
    }
}
''')
    environment = dict(os.environ, CLANG_MODULE_CACHE_PATH='/tmp/media-clang-cache', SWIFTPM_MODULECACHE_OVERRIDE='/tmp/media-swift-cache')
    raise SystemExit(subprocess.run(['swift', 'test', '--build-system', 'native', '--package-path', str(directory), '--disable-sandbox', '--jobs', '4'], env=environment).returncode)
