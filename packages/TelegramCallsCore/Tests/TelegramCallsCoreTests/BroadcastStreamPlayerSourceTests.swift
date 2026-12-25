import MediaPlayerCore
import TelegramCore
import XCTest
@testable import TelegramCallsCore

final class BroadcastStreamPlayerSourceTests: XCTestCase {
    override class func setUp() {
        EngineTempBox.initializeShared(basePath: NSTemporaryDirectory() + UUID().uuidString, processType: "tests", launchSpecificId: 0)
    }

    private func file() -> EngineTempBoxFile { EngineTempBox.shared.tempFile(fileName: "part.mp4") }

    func testPartsAreShownInOrderAndFollowEachOthersSound() {
        var shown: [[MediaPart]] = []
        let source = BroadcastStreamPlayerSource(show: { shown.append($0) })
        XCTAssertTrue(shown.isEmpty)
        source.add(segmentTimestampMs: 5_000, sliceFile: file(), audioDurationSeconds: 1.02, codecName: "h264")
        source.add(segmentTimestampMs: 6_000, sliceFile: file(), audioDurationSeconds: nil)
        source.add(segmentTimestampMs: 4_000, sliceFile: file(), audioDurationSeconds: 1)
        XCTAssertEqual(shown.map { $0.map(\.startTime) }, [[5], [5, 6], [4, 5, 6]])
        XCTAssertEqual(shown.last?.map(\.endTime), [5, 6, 7])
        XCTAssertEqual(shown.last?.map(\.offsetTime), [4, 5, 6.02])
        XCTAssertEqual(shown.last?.map(\.codecName), [nil, "h264", nil])
        XCTAssertEqual(source.partTimestampsMs, [4_000, 5_000, 6_000])
    }

    func testAPartIsReplacedAndPlayedOnesLeave() throws {
        var shown: [[MediaPart]] = []
        let source = BroadcastStreamPlayerSource(show: { shown.append($0) })
        let first = file(), second = file()
        source.add(segmentTimestampMs: 1_000, sliceFile: first, audioDurationSeconds: 1)
        source.add(segmentTimestampMs: 1_000, sliceFile: second, audioDurationSeconds: 1)
        XCTAssertEqual(shown.last?.map(\.file.path), [second.path])
        source.removePlayed(before: 3_000)
        source.remove(timestampsMs: [2_000])
        XCTAssertEqual(shown.count, 2)
        source.removePlayed(before: 3_001)
        XCTAssertEqual(shown.count, 3)
        XCTAssertEqual(source.partTimestampsMs, [])
        source.removeAll()
        XCTAssertEqual(shown.count, 3)
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.1))
        XCTAssertFalse(FileManager.default.fileExists(atPath: (first.path as NSString).deletingLastPathComponent))
        XCTAssertFalse(FileManager.default.fileExists(atPath: (second.path as NSString).deletingLastPathComponent))
    }
}
