import Testing
import VideoThumbnailTiming

struct VideoThumbnailRequestsTests {
    @Test func rejectsInvalidSchedules() {
        let inputs: [([Int64], Int32)] = [
            ([], 1), ([-1, 0], 1), ([0, 2, 1], 1), ([0], 0), ([0], -1),
            (Array(repeating: 0, count: 4097), 1)
        ]
        for (ticks, timescale) in inputs {
            #expect(VideoThumbnailRequests(ticks: ticks, timescale: timescale) == nil)
        }
    }

    @Test func shortClipGroupsRepeatedTicksAndAcceptsReverseReplies() throws {
        let timescale = Int32.max - 1
        let schedule = try #require(VideoThumbnailSchedule(durationTicks: 3, timescale: timescale, count: 7))
        var requests = try #require(VideoThumbnailRequests(ticks: schedule.ticks, timescale: schedule.timescale))
        #expect(requests.ticks == [0, 1, 2])
        #expect(requests.timescale == timescale)
        #expect(requests.count == 7)
        #expect(!requests.isComplete)
        #expect(requests.take(value: 1, timescale: timescale / 2, epoch: 0) == 5 ..< 7)
        #expect(requests.take(value: 2, timescale: timescale, epoch: 0) == nil)
        #expect(requests.take(value: 1, timescale: timescale, epoch: 0) == 3 ..< 5)
        #expect(!requests.isComplete)
        #expect(requests.take(value: 0, timescale: 1, epoch: 0) == 0 ..< 3)
        #expect(requests.isComplete)
        #expect(requests.take(value: 0, timescale: .max, epoch: 0) == nil)
        #expect(requests.ticks == [0, 1, 2] && requests.count == 7)
    }

    @Test func invalidRepliesDoNotConsumeSlots() throws {
        var requests = try #require(VideoThumbnailRequests(ticks: [1], timescale: 2))
        let replies: [(Int64, Int32, Int64)] = [
            (1, 2, 1), (1, 2, -1), (1, 0, 0), (1, -2, 0), (-1, 2, 0),
            (.min, 2, 0), (0, 2, 0), (2, 3, 0), (1, 3, 0), (.max, 1, 0)
        ]
        for (value, timescale, epoch) in replies {
            #expect(requests.take(value: value, timescale: timescale, epoch: epoch) == nil)
            #expect(!requests.isComplete)
        }
        #expect(requests.take(value: 2, timescale: 4, epoch: 0) == 0 ..< 1)
        #expect(requests.isComplete)
    }

    @Test func preservesExactTicksNearIntegerLimits() throws {
        let evenTick = Int64.max - 1
        let timescale = Int32.max - 1
        var requests = try #require(VideoThumbnailRequests(ticks: [evenTick, .max], timescale: timescale))
        #expect(requests.take(value: .max, timescale: .max, epoch: 0) == nil)
        #expect(requests.take(value: evenTick - 1, timescale: timescale, epoch: 0) == nil)
        #expect(requests.take(value: .max, timescale: timescale, epoch: 0) == 1 ..< 2)
        #expect(!requests.isComplete)
        #expect(requests.take(value: evenTick / 2, timescale: timescale / 2, epoch: 0) == 0 ..< 1)
        #expect(requests.isComplete)
    }

    @Test func matchesAllSlotsInMixedOrderAtCapacity() throws {
        let count = 4096
        let ticks = (0 ..< count).map(Int64.init)
        var requests = try #require(VideoThumbnailRequests(ticks: ticks, timescale: 600))
        #expect(requests.ticks == ticks && requests.count == count)
        for offset in 0 ..< count {
            let slot = offset.isMultiple(of: 2) ? offset / 2 : count - 1 - offset / 2
            #expect(!requests.isComplete)
            #expect(requests.take(value: ticks[slot] * 2, timescale: 1200, epoch: 0) == slot ..< (slot + 1))
        }
        #expect(requests.isComplete)
    }
}
