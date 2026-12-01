from pathlib import Path
import os
import subprocess
import tempfile

repo = Path(__file__).resolve().parents[3]
source = repo / 'packages/TelegramMedia/Sources/IsolatedChunkMediaDataReader.swift'
assert source.exists(), 'Chunk media still constructs in-process parsers: isolated reader is absent'
chunk = (repo / 'packages/TelegramMedia/Sources/ChunkMediaPlayerV2.swift').read_text()
assert 'IsolatedChunkMediaDataReader(' in chunk, 'Chunk playback must use the isolated reader'
with tempfile.TemporaryDirectory(prefix='media-chunk-reader-') as directory:
    root = Path(directory)
    (root / 'Sources/ChunkReaderHarness').mkdir(parents=True)
    (root / 'Tests/ChunkReaderHarnessTests').mkdir(parents=True)
    package = repo / 'packages/MediaDecodeXPC'
    (root / 'Package.swift').write_text(f'''// swift-tools-version:5.5
import PackageDescription
let package = Package(name: "ChunkReaderHarness", platforms: [.macOS(.v10_13)], dependencies: [.package(path: "{package}")], targets: [.target(name: "ChunkReaderHarness", dependencies: [.product(name: "MediaDecodeXPC", package: "MediaDecodeXPC")]), .testTarget(name: "ChunkReaderHarnessTests", dependencies: ["ChunkReaderHarness", .product(name: "MediaDecodeXPC", package: "MediaDecodeXPC")])])
''')
    text = source.read_text().replace('import SwiftSignalKit\n', '').replace('import TelegramMediaPlayer\n', '')
    (root / 'Sources/ChunkReaderHarness/Reader.swift').write_text(text)
    frame = (repo / 'packages/TelegramMedia/Sources/IsolatedMediaFrameSource.swift').read_text().split('func isolatedMediaAudioTrackFrame(', 1)[1]
    support = '''import Foundation
import CoreMedia
import AudioToolbox
import MediaDecodeXPC
final class Queue {
    var delayed: [() -> Void] = []
    func async(_ action: @escaping () -> Void) { action() }
    func after(_ time: Double, _ action: @escaping () -> Void) { delayed.append(action) }
}
enum MediaDataReaderReadSampleBufferResult { case frame(CMSampleBuffer), waitingForMoreData, endOfStream, error }
protocol MediaDataReader: AnyObject { var hasVideo: Bool { get }; var hasAudio: Bool { get }; var videoRotationAngle: Double { get }; func readSampleBuffer() -> MediaDataReaderReadSampleBufferResult }
struct MediaTrackFrame { enum Kind { case audio }; let type: Kind; let sampleBuffer: CMSampleBuffer; let resetDecoder: Bool; let decoded: Bool }
func isolatedMediaTrackFrame(_ frame: MediaDecodeVideoFrame) -> MediaTrackFrame? { nil }
'''
    (root / 'Sources/ChunkReaderHarness/Support.swift').write_text(support + 'func isolatedMediaAudioTrackFrame(' + frame)
    tests = (repo / 'tools/tests/media-chunk-reader/Tests/ReaderTests.swift').read_text().replace('import MediaDecodeXPC', '@testable import MediaDecodeXPC')
    (root / 'Tests/ChunkReaderHarnessTests/ReaderTests.swift').write_text(tests)
    env = dict(os.environ, CLANG_MODULE_CACHE_PATH=str(root / 'clang-cache'), SWIFTPM_MODULECACHE_OVERRIDE=str(root / 'swift-cache'))
    result = subprocess.run(['swift', 'test', '--build-system', 'native', '--package-path', str(root), '--scratch-path', str(root / '.build'), '--disable-sandbox'], env=env)
    raise SystemExit(result.returncode)
