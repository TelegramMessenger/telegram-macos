import XCTest
import CoreMedia
@testable import MediaDecodeXPC

final class MediaDecodeValidationTests: XCTestCase {
    func testAcceptsStreamFrameRateAndRejectsInvalidWireValues() {
        let base: [Int64] = [1920, 1080, 0, 0, 1, 1, 0, Int64(bitPattern: 1.0.bitPattern)] + Array(repeating: 0, count: 7)
        for rate in [7.5, 29.97, 24.0, 30.0] {
            XCTAssertEqual(MediaDecodeInfo(wire: MediaDecodeWire.encode(base + [Int64(bitPattern: rate.bitPattern)]))?.frameRate, rate)
        }
        for rate in [Double.nan, .infinity, -.infinity, -1, 1001] {
            XCTAssertNil(MediaDecodeInfo(wire: MediaDecodeWire.encode(base + [Int64(bitPattern: rate.bitPattern)])))
        }
    }

    func testAudioBootstrapWordIsNotInterpretedAsVideoFrameRate() {
        let values: [Int64] = [0, 0, 44100, 2, 1, 1, 0, Int64(bitPattern: 1.0.bitPattern)] + Array(repeating: 0, count: 7) + [32768]
        let info = MediaDecodeInfo(wire: MediaDecodeWire.encode(values))
        XCTAssertEqual(info?.frameRate, 0)
        XCTAssertEqual(info?.sampleRate, 44100)
        XCTAssertEqual(info?.channels, 2)
    }

    func testRejectsMalformedInfoBeforeAllocating() {
        XCTAssertNil(MediaDecodeInfo(wire: Data()))
        XCTAssertNil(MediaDecodeInfo(wire: MediaDecodeWire.encode([16385, 1080, 0, 0, 1, 1, 0, 1])))
        XCTAssertNil(MediaDecodeInfo(wire: MediaDecodeWire.encode([1920, 1080, 0, 0, 1, 0, 0, 1])))
        XCTAssertNil(MediaDecodeInfo(wire: MediaDecodeWire.encode([0, 0, 192001, 2, 1, 1, 0, 1])))
        XCTAssertNil(MediaDecodeInfo(wire: MediaDecodeWire.encode([0, 0, 48000, 3, 1, 1, 0, 1])))
    }

    func testRejectsDurationsOutsideDownstreamIntegerRange() {
        for value in [Int64.max, Int64(Int32.max) + 1] {
            for dimensions: [Int64] in [[1920, 1080, 0, 0], [0, 0, 48000, 2]] {
                XCTAssertNil(MediaDecodeInfo(wire: MediaDecodeWire.encode(dimensions + [value, 1, 0, 1])))
            }
        }
        let value = Int64(Int32.max) * 1000
        let info = MediaDecodeInfo(wire: MediaDecodeWire.encode([1920, 1080, 0, 0, value, 1000, 0, 1]))
        XCTAssertEqual(info?.duration, CMTime(value: value, timescale: 1000))
    }

    func testPreservesExactPresentationTime() {
        let info = MediaDecodeInfo(wire: MediaDecodeWire.encode([1920, 1080, 0, 0, 9009, 30000, 0, 1]))
        XCTAssertEqual(info?.duration, CMTime(value: 9009, timescale: 30000))
        XCTAssertEqual(MediaDecodeWire.decode(MediaDecodeWire.encode([Int64.min, Int64.max]), count: 2), [Int64.min, Int64.max])
        XCTAssertNil(MediaDecodeWire.decode(Data(repeating: 0, count: 17), count: 2))
    }

    func testOldAmbiguousCrashJournalCannotKeepAHealthyFilePoisoned() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        let key = String(repeating: "a", count: 64)
        try Data((key + "\n").utf8).write(to: file)
        let policy = MediaDecodeFailurePolicy(poisonFile: file)
        XCTAssertFalse(policy.contains(key))
    }

    func testPoisonRequiresExplicitAttributionAndSurvivesRestart() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        let a = String(repeating: "a", count: 64)
        let b = String(repeating: "b", count: 64)
        var policy = MediaDecodeFailurePolicy(poisonFile: file)
        policy.record(key: a, marker: 1)
        XCTAssertFalse(policy.contains(a))
        policy.record(key: a, marker: 0)
        XCTAssertFalse(policy.contains(a))
        policy.record(key: a, marker: 2)
        XCTAssertTrue(policy.contains(a))
        XCTAssertFalse(policy.contains(b))
        policy = MediaDecodeFailurePolicy(poisonFile: file)
        XCTAssertTrue(policy.contains(a))
        XCTAssertFalse(policy.contains(b))
    }

    func testPoisonStorageIsBoundedAndRejectsNonHashes() {
        var policy = MediaDecodeFailurePolicy(maximumCount: 2)
        policy.record(key: "path/to/private/file", marker: 2)
        XCTAssertFalse(policy.contains("path/to/private/file"))
        for byte in ["a", "b", "c"] {
            policy.record(key: String(repeating: byte, count: 64), marker: 2)
        }
        XCTAssertFalse(policy.contains(String(repeating: "a", count: 64)))
        XCTAssertTrue(policy.contains(String(repeating: "c", count: 64)))
    }
}
