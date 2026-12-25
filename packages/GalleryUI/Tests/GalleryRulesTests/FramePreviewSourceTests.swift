import SwiftSignalKit
import XCTest
@testable import GalleryRules

private final class Stream: FramePreviewStream {
    var timestamps: [Double] = []
    var reply: (@escaping (Bool) -> Void) -> Void = { $0(true) }
    var result: Result<Int?, FramePreviewFailure> = .success(nil)
    var results: [Result<Int?, FramePreviewFailure>] = []
    var reads = 0
    var closed = false

    func seek(toSeconds seconds: Double, preferredTimescale: Int32, completion: @escaping (Bool) -> Void) {
        XCTAssertEqual(preferredTimescale, 1_000_000)
        timestamps.append(seconds)
        reply(completion)
    }

    func read(completion: @escaping (Result<Int?, FramePreviewFailure>) -> Void) {
        reads += 1
        completion(results.isEmpty ? result : results.removeFirst())
    }

    func image(_ frame: Int) -> String? { "frame \(frame)" }
    func close() { closed = true }
}

final class FramePreviewSourceTests: XCTestCase {
    private var reopened: [Int] = []
    private var retried: [Int] = []

    private func source(_ streams: [Result<Stream, FramePreviewFailure>], queue: Queue = Queue(name: "test-frame-preview")) -> FramePreviewSource<Stream> {
        var streams = streams
        return FramePreviewSource(queue: queue, delays: FramePreviewDelays(
            reopen: { self.reopened.append($0); return 0 },
            busy: { self.retried.append($0); return 0.001 }
        )) { complete in
            complete(streams.count > 1 ? streams.removeFirst() : streams[0])
            return EmptyDisposable
        }
    }

    @discardableResult
    private func request(_ time: Double, from source: FramePreviewSource<Stream>) -> String? {
        let done = expectation(description: "preview at \(time)")
        var received: String?
        let disposable = source.takeFrame(at: time).start(next: { result in
            if case let .image(image) = result { received = image }
        }, completed: { done.fulfill() })
        wait(for: [done], timeout: 3)
        disposable.dispose()
        withExtendedLifetime(source) {}
        return received
    }

    func testFiniteSecondsAndTerminalReadFailure() {
        let stream = Stream()
        let preview = source([.success(stream)])
        for time in [-3.0, 1.234567, .nan, .infinity] { request(time, from: preview) }
        XCTAssertEqual(stream.timestamps, [0, 1.234567])
        XCTAssertEqual(stream.reads, 2)
        stream.result = .failure(.permanent)
        request(3, from: preview)
        request(4, from: preview)
        XCTAssertEqual(stream.timestamps, [0, 1.234567, 3])
        XCTAssertEqual(stream.reads, 3)
        XCTAssertTrue(stream.closed)
        XCTAssertEqual(reopened, [])
    }

    func testCancelledAndRejectedSeeksDoNotRead() throws {
        let stream = Stream()
        let preview = source([.success(stream)])
        let started = expectation(description: "first seek")
        var reply: ((Bool) -> Void)?
        stream.reply = { reply = $0; started.fulfill() }
        let pending = preview.takeFrame(at: 2).start()
        wait(for: [started], timeout: 3)
        pending.dispose()
        stream.reply = { $0(false) }
        try XCTUnwrap(reply)(true)
        request(3, from: preview)
        XCTAssertEqual(stream.timestamps, [2, 3])
        XCTAssertEqual(stream.reads, 0)
    }

    func testBusyReadsAreRepeatedAndCountedFromZeroAgain() {
        let stream = Stream()
        let preview = source([.success(stream)])
        stream.results = [.failure(.busy), .failure(.busy), .success(7), .failure(.busy), .success(8)]
        XCTAssertEqual(request(1, from: preview), "frame 7")
        XCTAssertEqual(request(2, from: preview), "frame 8")
        XCTAssertEqual(retried, [0, 1, 0])
        XCTAssertEqual(stream.timestamps, [1, 2])
    }

    func testTemporaryFailureOpensAnotherStream() {
        let first = Stream()
        let second = Stream()
        first.result = .failure(.temporary)
        second.result = .success(5)
        let preview = source([.failure(.temporary), .success(first), .success(second)])
        XCTAssertNil(request(1, from: preview))
        XCTAssertTrue(first.closed)
        XCTAssertEqual(request(2, from: preview), "frame 5")
        XCTAssertEqual(reopened, [0, 0])
        XCTAssertFalse(second.closed)
    }

    func testPreviewsTakeOnlyTheLatestTimeWhileAFrameIsRead() throws {
        let stream = Stream()
        stream.result = .success(1)
        let previews = FramePreviews<Stream> { self.source([.success(stream)], queue: $0) }
        let started = expectation(description: "first seek")
        let finished = expectation(description: "two images")
        finished.expectedFulfillmentCount = 2
        var reply: ((Bool) -> Void)?
        stream.reply = { reply = $0; started.fulfill() }
        let disposable = previews.generatedFrames.start(next: { update in
            if case .image = update { finished.fulfill() }
        })
        previews.generateFrame(at: 1)
        wait(for: [started], timeout: 3)
        previews.generateFrame(at: 2)
        previews.generateFrame(at: 3)
        previews.generateFrame(at: 4)
        let queued = expectation(description: "requests are queued")
        stream.reply = { $0(true) }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { queued.fulfill() }
        wait(for: [queued], timeout: 3)
        try XCTUnwrap(reply)(true)
        wait(for: [finished], timeout: 3)
        disposable.dispose()
        XCTAssertEqual(stream.timestamps, [1, 4])
    }
}
