import Testing
import VideoThumbnailTiming
#if canImport(CoreMedia)
import CoreMedia
#endif

struct VideoThumbnailScheduleTests {
    @Test func rejectsInvalidInput() {
        let inputs: [(Int64, Int32, Int)] = [
            (0, 600, 10), (-1, 600, 10), (.min, 600, 10), (6000, 0, 10), (6000, -600, 10),
            (6000, 600, 0), (6000, 600, -1), (6000, 600, 4097), (6000, 600, .max)
        ]
        for (ticks, timescale, count) in inputs {
            #expect(VideoThumbnailSchedule(durationTicks: ticks, timescale: timescale, count: count) == nil)
        }
    }

    @Test func singleThumbnailUsesFirstFrame() {
        for ticks in [1, 6000, Int64.max] {
            #expect(VideoThumbnailSchedule(durationTicks: ticks, timescale: 600, count: 1)?.ticks == [0])
        }
    }

    @Test func moreThumbnailsThanTicksKeepsDistinctTimes() throws {
        let schedule = try #require(VideoThumbnailSchedule(durationTicks: 3, timescale: 600, count: 7))
        #expect(schedule.ticks == [0, 1, 2, 3, 4, 5, 6])
        #expect(schedule.timescale == 1400)
    }

    @Test func samplesDivideOrdinaryClipsExactly() throws {
        let durations: [(Int64, Int32)] = [
            (6000, 600), (1, 1), (3, 600), (1001, 30000), (300 * 1001, 30000),
            (1439 * 1001, 24000), (5 * 1001, 60000), (12345, 44100), (7 * 90000 + 1, 90000), (5_005_000_000, 1_000_000_000)
        ]
        for (ticks, timescale) in durations {
            for count in [1, 2, 7, 10, 20, 33] {
                let schedule = try #require(VideoThumbnailSchedule(durationTicks: ticks, timescale: timescale, count: count))
                #expect(schedule.timescale > 0)
                #expect(schedule.ticks.count == count)
                for (index, value) in schedule.ticks.enumerated() {
                    let actual = value.multipliedFullWidth(by: Int64(timescale) * Int64(count))
                    let expected = ticks.multipliedFullWidth(by: Int64(schedule.timescale) * Int64(index))
                    #expect(actual == expected)
                    #if canImport(CoreMedia)
                    let duration = CMTime(value: ticks, timescale: timescale)
                    let time = CMTimeMultiplyByRatio(duration, multiplier: Int32(index), divisor: Int32(count))
                    #expect(!time.hasBeenRounded)
                    #expect(CMTimeCompare(CMTime(value: value, timescale: schedule.timescale), time) == 0)
                    #endif
                }
            }
        }
    }

    @Test func roundsDownToSourceTicksWhenExactTimesDoNotFit() throws {
        let cases: [(Int64, Int32, Int)] = [
            (.max, 1, 4096), (.max, .max, 4096), (10, .max, 4096), (1_234_567_891, 1_000_000_000, 10)
        ]
        for (ticks, timescale, count) in cases {
            let schedule = try #require(VideoThumbnailSchedule(durationTicks: ticks, timescale: timescale, count: count))
            let (whole, remainder) = ticks.quotientAndRemainder(dividingBy: Int64(count))
            let expected = (0 ..< Int64(count)).map { whole * $0 + remainder * $0 / Int64(count) }
            #expect(schedule.timescale == timescale)
            #expect(schedule.ticks == expected)
        }
    }
}
