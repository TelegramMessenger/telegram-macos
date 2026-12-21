import XCTest
import CoreMedia
@testable import TelegramMediaImages

final class VideoThumbnailScheduleTests: XCTestCase {
    private func assertOrderedInsideClip(_ schedule: VideoThumbnailSchedule, duration: CMTime, count: Int, line: UInt = #line) {
        let times = schedule.ticks.map { CMTime(value: $0, timescale: schedule.timescale) }
        XCTAssertEqual(times.count, count, line: line)
        XCTAssertEqual(schedule.ticks.first, 0, line: line)
        XCTAssertEqual(schedule.ticks, schedule.ticks.sorted(), line: line)
        XCTAssertTrue(times.allSatisfy { CMTimeCompare($0, .zero) >= 0 && CMTimeCompare($0, duration) < 0 }, line: line)
    }

    func testRejectsInvalidInput() {
        for (ticks, timescale, count) in [(0, 600, 10), (-1, 600, 10), (Int64.min, 600, 10), (6000, 0, 10), (6000, -600, 10), (6000, 600, 0), (6000, 600, -1), (6000, 600, 4097)] as [(Int64, Int32, Int)] {
            XCTAssertNil(VideoThumbnailSchedule(durationTicks: ticks, timescale: timescale, count: count), "\(ticks)/\(timescale) x\(count)")
        }
    }

    func testSingleThumbnailUsesFirstFrame() throws {
        for ticks in [1, 6000, Int64.max] as [Int64] {
            XCTAssertEqual(try XCTUnwrap(VideoThumbnailSchedule(durationTicks: ticks, timescale: 600, count: 1)).ticks, [0])
        }
    }

    func testMoreThumbnailsThanTicksKeepsDistinctTimes() throws {
        let schedule = try XCTUnwrap(VideoThumbnailSchedule(durationTicks: 3, timescale: 600, count: 7))
        XCTAssertEqual(schedule.ticks, [0, 1, 2, 3, 4, 5, 6])
        XCTAssertEqual(schedule.timescale, 1400)
        assertOrderedInsideClip(schedule, duration: CMTime(value: 3, timescale: 600), count: 7)
    }

    func testMatchesCoreMediaForOrdinaryClips() throws {
        let durations: [(Int64, Int32)] = [(6000, 600), (1, 1), (3, 600), (1001, 30000), (300 * 1001, 30000), (1439 * 1001, 24000), (5 * 1001, 60000), (12345, 44100), (7 * 90000 + 1, 90000), (5_005_000_000, 1_000_000_000)]
        for (ticks, timescale) in durations {
            let duration = CMTime(value: ticks, timescale: timescale)
            for count in [1, 2, 7, 10, 20, 33] {
                let schedule = try XCTUnwrap(VideoThumbnailSchedule(durationTicks: ticks, timescale: timescale, count: count))
                assertOrderedInsideClip(schedule, duration: duration, count: count)
                for (index, value) in schedule.ticks.enumerated() {
                    let expected = CMTimeMultiplyByRatio(duration, multiplier: Int32(index), divisor: Int32(count))
                    XCTAssertFalse(expected.hasBeenRounded)
                    XCTAssertEqual(CMTimeCompare(CMTime(value: value, timescale: schedule.timescale), expected), 0, "\(ticks)/\(timescale) \(index)/\(count)")
                }
            }
        }
    }

    func testFallsBackToSourceTicksWhenExactTimesDoNotFit() throws {
        for (ticks, timescale, count) in [(Int64.max, 1, 4096), (Int64.max, Int32.max, 4096), (10, Int32.max, 4096), (1_234_567_891, 1_000_000_000, 10)] as [(Int64, Int32, Int)] {
            let schedule = try XCTUnwrap(VideoThumbnailSchedule(durationTicks: ticks, timescale: timescale, count: count))
            XCTAssertEqual(schedule.timescale, timescale)
            assertOrderedInsideClip(schedule, duration: CMTime(value: ticks, timescale: timescale), count: count)
        }
        XCTAssertEqual(VideoThumbnailSchedule(durationTicks: 1_234_567_891, timescale: 1_000_000_000, count: 10)?.ticks.last, 1_111_111_101)
    }
}
