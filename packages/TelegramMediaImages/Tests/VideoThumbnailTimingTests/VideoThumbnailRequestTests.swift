import Dispatch
import Testing
import VideoThumbnailTiming

struct VideoThumbnailRequestTests {
    private final class Generator {
        let queue = DispatchQueue(label: "thumbnail-test")
        var reply: VideoThumbnailRequest<Int>.Reply?
        var cancellations = 0
        var results: [[Int?]] = []
        var completions: [Bool] = []

        func start(gradually: Bool = true, ticks: [Int64] = [0, 0, 1]) -> VideoThumbnailRequest<Int> {
            VideoThumbnailRequest(queue: queue, gradually: gradually, requests: {
                VideoThumbnailRequests(ticks: ticks, timescale: 2)
            }, generate: { requests, reply in
                #expect(requests.ticks == [0, 1])
                self.reply = reply
                return { self.cancellations += 1 }
            }, update: { frames, complete in
                self.results.append(frames)
                self.completions.append(complete)
            })
        }
    }

    @Test func partialFailureAndLateReplies() {
        let source = Generator()
        let request = source.start()
        source.queue.sync {}
        source.reply?(2, 4, 0, 42)
        source.reply?(1, 2, 0, 99)
        source.reply?(0, 2, 0, nil)
        source.reply?(0, 2, 0, 1)
        source.queue.sync {}
        request.cancel()
        source.queue.sync {}
        #expect(source.results == [[nil, nil, 42], [nil, nil, 42]])
        #expect(source.completions == [false, true])
        #expect(source.cancellations == 0)
    }

    @Test func finalOnlyKeepsRepeatedSlots() {
        let source = Generator()
        let request = source.start(gradually: false)
        source.queue.sync {}
        source.reply?(0, 2, 0, 7)
        source.reply?(1, 2, 0, nil)
        source.queue.sync {}
        request.cancel()
        #expect(source.results == [[7, 7, nil]])
        #expect(source.completions == [true])
    }

    @Test func invalidTimingCompletesWithoutGenerator() {
        let source = Generator()
        let request = source.start(ticks: [])
        source.queue.sync {}
        request.cancel()
        #expect(source.reply == nil)
        #expect(source.results == [[]])
        #expect(source.completions == [true])
    }

    @Test func cancellationBeforeStart() {
        let source = Generator()
        source.queue.sync { source.start().cancel() }
        source.queue.sync {}
        #expect(source.reply == nil)
        #expect(source.results.isEmpty)
    }

    @Test func cancellationDiscardsQueuedAndLateFrames() {
        let source = Generator()
        let request = source.start()
        source.queue.sync {
            source.reply?(0, 2, 0, 1)
            request.cancel()
            request.cancel()
        }
        source.queue.sync {}
        source.reply?(1, 2, 0, 2)
        source.queue.sync {}
        #expect(source.cancellations == 1)
        #expect(source.results.isEmpty)
    }
}
