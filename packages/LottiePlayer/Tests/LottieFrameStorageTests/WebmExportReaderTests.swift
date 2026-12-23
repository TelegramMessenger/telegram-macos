import Foundation
import LottieFrameStorage
import XCTest

final class WebmExportReaderTests: XCTestCase {
    private final class Producer {
        private var replies: Array<WebmExportReader.Read<[UInt8]>>.Iterator
        private var onAvailable: (() -> Void)?

        init(_ replies: [WebmExportReader.Read<[UInt8]>]) {
            self.replies = replies.makeIterator()
        }

        func setOnAvailable(_ callback: @escaping () -> Void) {
            onAvailable = callback
        }

        func take() -> WebmExportReader.Read<[UInt8]> {
            let reply = replies.next() ?? .end
            if case .waiting = reply, let onAvailable {
                DispatchQueue.global().async { onAvailable() }
            }
            return reply
        }
    }

    func testCacheHitAndFinishedMissLeaveTheDecoderAtTheFirstFrame() throws {
        let layout = try XCTUnwrap(WebmFrameLayout(size: CGSize(width: 1, height: 1), backingScale: 1) { _, _ in 4 })
        let cached: [UInt8] = [10, 20, 30, 255]
        let first: [UInt8] = [40, 50, 60, 255]
        var frames = [first].makeIterator()
        var reader = WebmExportReader(layout: layout, fps: 60, read: { frames.next().map(WebmExportReader.Read<[UInt8]>.sample) ?? .end },
                                      onAvailable: { _ in }) { bytes, _, _, _ in Data(bytes) }
        XCTAssertEqual(reader.fps, 30)
        XCTAssertEqual(reader.frame(cached: cached, finished: true), .pixels(cached, fromCache: true))
        XCTAssertEqual(reader.frame(cached: nil, finished: true), .end)
        XCTAssertEqual(reader.frame(cached: nil, finished: false), .pixels(first, fromCache: false))
        XCTAssertEqual(reader.frame(cached: nil, finished: false), .end)
        reader.releaseDecoder()
        XCTAssertEqual(reader.frame(cached: cached, finished: true), .pixels(cached, fromCache: true))
        XCTAssertEqual(reader.frame(cached: nil, finished: false), .unavailable)
    }

    func testMissingImageAndShortConversionDoNotSignalEndOfStream() throws {
        let layout = try XCTUnwrap(WebmFrameLayout(size: CGSize(width: 2, height: 1), backingScale: 2) { _, _ in 20 })
        var samples = [0, 39, 40].makeIterator()
        let reader = WebmExportReader(layout: layout, fps: 24, read: { samples.next().map(WebmExportReader.Read<Int>.sample) ?? .end },
                                      onAvailable: { _ in }) { count, width, height, stride in
            XCTAssertEqual([width, height, stride], [4, 2, 20])
            return count == 0 ? nil : Data(count: count)
        }
        XCTAssertEqual(reader.fps, 24)
        XCTAssertEqual(reader.frame(cached: nil, finished: false), .unavailable)
        XCTAssertEqual(reader.frame(cached: nil, finished: false), .unavailable)
        XCTAssertEqual(reader.frame(cached: nil, finished: false), .pixels([UInt8](repeating: 0, count: 40), fromCache: false))
        XCTAssertEqual(reader.frame(cached: nil, finished: false), .end)
    }

    func testWaitingPreservesFrameCountAndReleasesProducer() throws {
        let layout = try XCTUnwrap(WebmFrameLayout(size: CGSize(width: 1, height: 1), backingScale: 1) { _, _ in 4 })
        let completed = expectation(description: "Read both frames and EOF")
        DispatchQueue.global().async {
            defer { completed.fulfill() }
            let first: [UInt8] = [1, 2, 3, 255]
            let second: [UInt8] = [4, 5, 6, 255]
            weak var released: Producer?
            func makeReader(_ producer: Producer) -> WebmExportReader {
                released = producer
                return WebmExportReader(layout: layout, fps: 24, timeout: .seconds(1), read: producer.take,
                                        onAvailable: producer.setOnAvailable) { bytes, _, _, _ in Data(bytes) }
            }
            var reader = makeReader(Producer([.waiting, .sample(first), .waiting, .sample(second), .end]))
            XCTAssertNotNil(released)
            XCTAssertEqual(reader.frame(cached: nil, finished: false), .pixels(first, fromCache: false))
            XCTAssertEqual(reader.frame(cached: nil, finished: false), .pixels(second, fromCache: false))
            XCTAssertEqual(reader.frame(cached: nil, finished: false), .end)
            reader.releaseDecoder()
            XCTAssertNil(released)
        }
        wait(for: [completed], timeout: 5)
    }

    func testFrameTimeoutAndProducerFailureAreUnavailable() throws {
        let layout = try XCTUnwrap(WebmFrameLayout(size: CGSize(width: 1, height: 1), backingScale: 1) { _, _ in 4 })
        let completed = expectation(description: "Timeout and failure are not EOF")
        DispatchQueue.global().async {
            defer { completed.fulfill() }
            var reads: [WebmExportReader.Read<[UInt8]>] = [.waiting, .failed, .end]
            let reader = WebmExportReader(layout: layout, fps: 24, timeout: .milliseconds(10), read: { reads.removeFirst() },
                                          onAvailable: { _ in }) { bytes, _, _, _ in Data(bytes) }
            XCTAssertEqual(reader.frame(cached: nil, finished: false), .unavailable)
            XCTAssertEqual(reader.frame(cached: nil, finished: false), .unavailable)
            XCTAssertEqual(reader.frame(cached: nil, finished: false), .end)
        }
        wait(for: [completed], timeout: 2)
    }

    func testOpeningTimesOutAndDoesNotRetainLateProducer() {
        let completed = expectation(description: "Late open is cancelled")
        DispatchQueue.global().async {
            defer { completed.fulfill() }
            var cancelled: (() -> Bool)?
            var reply: ((Producer?) -> Void)?
            let source: Producer? = WebmExportReader.open(timeout: .milliseconds(10)) {
                cancelled = $0
                reply = $1
            }
            XCTAssertNil(source)
            XCTAssertEqual(cancelled?(), true)
            var late: Producer? = Producer([])
            weak var released = late
            reply?(late)
            late = nil
            XCTAssertNil(released)
        }
        wait(for: [completed], timeout: 2)
    }
}
