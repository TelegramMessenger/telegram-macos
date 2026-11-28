import os
from pathlib import Path
import subprocess
import tempfile

root = Path(__file__).resolve().parents[3]
source = (root / 'packages/MediaDecodeXPC/Sources/MediaDecodeXPC/MediaDecodeClient.swift').read_text()
a = source.index('                let pts = CMTime(value: values[0]')
b = source.index('                if info.channels > 0 {', a)
timing = '        let duration = CMTime(value: values[1], timescale: Int32(values[2]))\n' + source[a:b]
recovery = source[source.index('struct MediaDecodeRecoveryBudget {'):source.index('final class MediaDecodeOperation {')]
c = source.index('                } else {\n                    guard values[3] == 0', b)
audio = source[b + len('                if info.channels > 0 {'):c]
protocol = (root / 'packages/MediaDecodeXPC/Sources/MediaDecodeXPC/MediaDecodeProtocol.swift').read_text()
frames = protocol[protocol.index('public enum MediaDecodePCMFormat'):protocol.index('public enum MediaDecodeOutput')]
with tempfile.TemporaryDirectory(prefix='media-audio-timing-') as directory:
    directory = Path(directory)
    (directory / 'Tests').mkdir()
    (directory / 'Package.swift').write_text('// swift-tools-version:5.9\nimport PackageDescription\nlet package = Package(name: "MediaAudioTiming", platforms: [.macOS(.v10_13)], targets: [.testTarget(name: "Tests", path: "Tests")])\n')
    (directory / 'Tests/Tests.swift').write_text('''import XCTest
import Foundation
import CoreMedia
''' + frames + '''
enum MediaDecodeOutput { case audio(MediaDecodeAudioFrame) }
enum MediaDecodeError: Error { case invalidReply }
enum MediaDecodeLimits { static let audioCapacity = 1048576 }
struct Info { let sampleRate = 44100; let channels = 2 }
struct Ring { let baseAddress = 0; let allocationSize = 1048576 }
func MDRingRead(_ address: Int, _ allocation: Int, _ capacity: Int, _ bytes: UnsafeMutableRawPointer?, _ size: Int) -> Int { memset(bytes!, 1, size); return size }
final class Entry {
    var assetOptions: Data?
    var recovery = MediaDecodeRecoveryBudget()
    let ring: Ring? = Ring()
    var discardBefore = CMTime.zero
    var resumeTime = CMTime.zero
}
final class Client {
    let entry = Entry()
    var discarded = 0
    func close(_ token: Int) {}
    func read(_ token: Int, completion: (Result<MediaDecodeOutput?, MediaDecodeError>) -> Void) { discarded += 1; completion(.success(nil)) }
    func decode(_ values: [Int64], completion: (Result<MediaDecodeOutput?, MediaDecodeError>) -> Void) {
        let info = Info()
        let surface: Int? = nil
        let token = 0
''' + timing + '\n        do {\n' + audio + '\n        }\n' + '''
    }
}
final class AudioTimingTests: XCTestCase {
    func testDurationAndRecoveryPositionFollowResampledPCM() {
        let client = Client()
        client.decode([-312, 648, 48000, 579, 579 * 4, 0, 0, 0, 0, 0]) { result in
            guard case let .success(.audio(frame)) = result else { XCTFail("no audio"); return }
            XCTAssertEqual(frame.pts, CMTime(value: -312, timescale: 48000))
            XCTAssertEqual(frame.duration, CMTime(value: 579, timescale: 44100))
            XCTAssertEqual(frame.sampleCount, 579)
            XCTAssertEqual(frame.data, Data(repeating: 1, count: 579 * 4))
        }
        XCTAssertEqual(client.entry.resumeTime, CMTimeAdd(CMTime(value: -312, timescale: 48000), CMTime(value: 579, timescale: 44100)))
    }
    func testContainerDurationCannotDiscardStillPlayablePCM() {
        let client = Client()
        client.entry.discardBefore = CMTime(value: 101, timescale: 100)
        client.decode([48000, 1, 48000, 882, 882 * 4, 0, 0, 0, 0, 0]) { result in
            guard case let .success(.audio(frame)) = result else { XCTFail("PCM incorrectly discarded"); return }
            XCTAssertEqual(frame.pts, CMTime(value: 101, timescale: 100))
            XCTAssertEqual(frame.duration, CMTime(value: 441, timescale: 44100))
            XCTAssertEqual(frame.sampleCount, 441)
            XCTAssertEqual(frame.data, Data(repeating: 1, count: 441 * 4))
        }
        XCTAssertEqual(client.discarded, 0)
        XCTAssertEqual(client.entry.resumeTime, CMTime(value: 102, timescale: 100))
    }
    func testAlreadyDeliveredPCMIsSkippedAtItsExactEnd() {
        let client = Client()
        client.entry.discardBefore = CMTime(value: 102, timescale: 100)
        client.decode([48000, 1920, 48000, 882, 882 * 4, 0, 0, 0, 0, 0]) { result in
            if case .success(nil) = result {} else { XCTFail("already delivered PCM repeated") }
        }
        XCTAssertEqual(client.discarded, 1)
    }
}
''')
    with (directory / 'Tests/Tests.swift').open('a') as file:
        file.write(recovery)
    env = dict(os.environ, CLANG_MODULE_CACHE_PATH='/tmp/media-clang-cache', SWIFTPM_MODULECACHE_OVERRIDE='/tmp/media-swift-cache')
    raise SystemExit(subprocess.run(['swift', 'test', '--build-system', 'native', '--package-path', str(directory), '--disable-sandbox', '--jobs', '4'], env=env).returncode)
