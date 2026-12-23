import Testing
import VideoThumbnailTiming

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

    @Test func shortClipsMatchCoreMediaSamples() throws {
        let subTick = try #require(VideoThumbnailSchedule(durationTicks: 3, timescale: 600, count: 7))
        #expect(subTick.timescale == 1400 && subTick.ticks == [0, 1, 2, 3, 4, 5, 6])
        let ntsc = try #require(VideoThumbnailSchedule(durationTicks: 1001, timescale: 30000, count: 10))
        #expect(ntsc.timescale == 300000 && ntsc.ticks == [0, 1001, 2002, 3003, 4004, 5005, 6006, 7007, 8008, 9009])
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

    @Test func fillsGapsWithTheNearestFrameOrOnePlaceholder() {
        let gaps: [Int?] = [nil, 1, nil, 3, nil, nil, 6, nil]
        #expect(filledVideoThumbnails(gaps) { _ in nil } == [1, 1, 1, 3, 3, 6, 6, 6])
        #expect(filledVideoThumbnails(gaps) { -$0 } == [-1, 1, -1, 3, -1, -1, 6, -1])
        #expect(filledVideoThumbnails([nil, nil] as [Int?]) { _ in 0 }.isEmpty)
        #expect(filledVideoThumbnails([1, 2]) { _ in nil } == [1, 2])
    }
}
