import os
from pathlib import Path
import subprocess
import tempfile

root = Path(__file__).resolve().parents[3]
source = (root / 'packages/HLSPlayback/Tests/HLSPlaybackTests/HLSFragmentTimingTests.swift').read_text()
source = source.replace('@testable import HLSPlayback', '@testable import HLSPlayback\nimport MediaDecodeXPC\nimport MediaDecodeServer')
source = source.replace('HLSFragmentTiming.parse(', 'checkedTiming(')
benchmark = r"""
    func testTimingProbeCostAgainstUnchangedFragmentParser() throws {
        let data = self.part([self.video(), self.audio()])
        let path = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: path) }
        try data.write(to: path)
        let file = try FileHandle(forReadingFrom: path)
        defer { file.closeFile() }
        var baseline: [Double] = []
        var isolated: [Double] = []
        for index in 0..<200 {
            let measureBaseline = {
                let begin = DispatchTime.now().uptimeNanoseconds
                for _ in 0..<10 { precondition(HLSFragmentTiming.parse(data) != nil) }
                return Double(DispatchTime.now().uptimeNanoseconds - begin) / 10_000
            }
            let measureIsolated = {
                let begin = DispatchTime.now().uptimeNanoseconds
                for _ in 0..<10 { precondition(MediaDecodeTimingProbe.read(file: file, fragment: true) != nil) }
                return Double(DispatchTime.now().uptimeNanoseconds - begin) / 10_000
            }
            if index % 2 == 0 {
                baseline.append(measureBaseline()); isolated.append(measureIsolated())
            } else {
                isolated.append(measureIsolated()); baseline.append(measureBaseline())
            }
        }
        baseline.sort(); isolated.sort()
        print("fragment-timing unsigned_cpu baseline_us=\(baseline[100]) isolated_us=\(isolated[100]) ratio=\(isolated[100] / baseline[100]) extra_us=\(isolated[100] - baseline[100])")
    }
"""
source = source.replace('final class HLSFragmentTimingTests: XCTestCase {', 'final class HLSFragmentTimingTests: XCTestCase {' + benchmark)

source += '''
private func checkedTiming(_ data: Data) -> HLSFragmentTiming.Info? {
    let expected = HLSFragmentTiming.parse(data)
    guard let expected else { return nil }
    let path = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: path) }
    do {
        try data.write(to: path)
        let file = try FileHandle(forReadingFrom: path)
        defer { file.closeFile() }
        let wire = try XCTUnwrap(MediaDecodeTimingProbe.read(file: file, fragment: true))
        let actual = try XCTUnwrap(MediaDecodeTiming(wire: wire))
        XCTAssertEqual(actual.audio?.start, expected.audio?.start)
        XCTAssertEqual(actual.audio?.duration, expected.audio?.duration)
        XCTAssertEqual(actual.video?.start, expected.video?.start)
        XCTAssertEqual(actual.video?.duration, expected.video?.duration)
        XCTAssertEqual(actual.videoCodecName, expected.videoCodecName)
    } catch {
        XCTFail("Timing probe failed: \\(error)")
    }
    return expected
}
'''
with tempfile.TemporaryDirectory(prefix='media-timing-parity-') as temporary:
    path = Path(temporary)
    (path / 'Tests').mkdir()
    (path / 'Tests/TimingTests.swift').write_text(source)
    (path / 'Package.swift').write_text(f'''// swift-tools-version:5.9
import PackageDescription
let package = Package(name: "TimingParity", platforms: [.macOS(.v10_13)], dependencies: [.package(path: "{root / 'packages/MediaDecodeXPC'}"), .package(path: "{root / 'packages/HLSPlayback'}")], targets: [.testTarget(name: "Tests", dependencies: [.product(name: "MediaDecodeXPC", package: "MediaDecodeXPC"), .product(name: "MediaDecodeServer", package: "MediaDecodeXPC"), .product(name: "HLSPlayback", package: "HLSPlayback")], path: "Tests")])
''')
    env = dict(os.environ, CLANG_MODULE_CACHE_PATH='/tmp/media-clang-cache', SWIFTPM_MODULECACHE_OVERRIDE='/tmp/media-swift-cache')
    raise SystemExit(subprocess.run(['swift', 'test', '-c', 'release', '--build-system', 'native', '--package-path', str(path), '--disable-sandbox', '--jobs', '4'], env=env).returncode)
