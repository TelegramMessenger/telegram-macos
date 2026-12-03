import XCTest
import CoreMedia
import CoreGraphics
import SwiftSignalKit
@testable import MediaDecodeXPC

func isolatedMediaImage(_ frame: MediaDecodeVideoFrame, info: MediaDecodeInfo, maximumSize: CGSize) -> CGImage? { nil }

private final class PreviewStream: IsolatedMediaPreviewStream {
    let info = MediaDecodeInfo(wire: MediaDecodeWire.encode([32, 32, 0, 0, 10, 1, 0, Int64(bitPattern: Double(1).bitPattern)]))!
    var seeks: [CMTime] = []
    var seek: ((Bool) -> Void)?
    var readReply: ((Result<MediaDecodeOutput?, MediaDecodeError>) -> Void)?
    var onRead: (() -> Void)?
    var closed = 0
    func seek(to time: CMTime, completion: @escaping (Bool) -> Void) { seeks.append(time); seek = completion }
    func read(completion: @escaping (Result<MediaDecodeOutput?, MediaDecodeError>) -> Void) { readReply = completion; onRead?() }
    func close() { closed += 1 }
}

final class PreviewTests: XCTestCase {
    func testUnavailableServiceFinishesPreviewInsteadOfSticking() {
        let queue = Queue(name: "preview-test")
        let source = IsolatedMediaFramePreviewSource(queue: queue, open: { $0(.failure(.unavailable)); return EmptyDisposable })
        let finished = expectation(description: "finished")
        var request: Disposable?
        let ready = (source.ready |> filter { $0 } |> take(1)).start(next: { _ in
            request = source.takeFrame(at: 0).start(next: { result in
                if case .image(nil) = result { finished.fulfill() }
            })
        })
        wait(for: [finished], timeout: 2)
        request?.dispose(); ready.dispose()
    }

    func testPreviewSeeksBeforeReadingAndRetriesBackpressure() {
        let queue = Queue(name: "preview-test")
        let stream = PreviewStream()
        let source = IsolatedMediaFramePreviewSource(queue: queue, open: { $0(.success(stream)); return EmptyDisposable })
        let first = expectation(description: "first read")
        let retried = expectation(description: "retried")
        let finished = expectation(description: "finished")
        stream.onRead = { first.fulfill() }
        let request = source.takeFrame(at: 1.25).start(completed: { finished.fulfill() })
        queue.sync {
            XCTAssertEqual(stream.seeks, [CMTime(value: 1_250_000, timescale: 1_000_000)])
            XCTAssertNil(stream.readReply)
            stream.seek?(true)
        }
        wait(for: [first], timeout: 2)
        queue.sync {
            stream.onRead = { retried.fulfill() }
            stream.readReply?(.failure(.busy))
        }
        wait(for: [retried], timeout: 2)
        queue.sync { stream.readReply?(.success(nil)) }
        wait(for: [finished], timeout: 2)
        request.dispose()
    }

    func testCancelledReadCannotOverlapOrCompleteNextSeek() {
        let queue = Queue(name: "preview-test")
        let stream = PreviewStream()
        let source = IsolatedMediaFramePreviewSource(queue: queue, open: { $0(.success(stream)); return EmptyDisposable })
        let firstRead = expectation(description: "first read")
        stream.onRead = { firstRead.fulfill() }
        let first = source.takeFrame(at: 1).start(next: { result in
            if case .image = result { XCTFail("cancelled request delivered") }
        })
        queue.sync { stream.seek?(true) }
        wait(for: [firstRead], timeout: 2)
        first.dispose()
        let completed = expectation(description: "new seek completed")
        let second = source.takeFrame(at: 2).start(completed: { completed.fulfill() })
        queue.sync {
            XCTAssertEqual(stream.seeks.count, 1)
            stream.readReply?(.success(nil))
        }
        queue.sync {
            XCTAssertEqual(stream.seeks.count, 2)
            stream.seek?(false)
        }
        wait(for: [completed], timeout: 2)
        second.dispose()
    }

    func testReleaseClosesStreamAndCancelsOpenProvider() {
        let queue = Queue(name: "preview-test")
        let stream = PreviewStream()
        var disposed = false
        var source: IsolatedMediaFramePreviewSource? = IsolatedMediaFramePreviewSource(queue: queue, open: { completion in
            completion(.success(stream))
            return ActionDisposable { disposed = true }
        })
        queue.sync {}
        weak var weakSource = source
        source = nil
        XCTAssertNil(weakSource)
        XCTAssertEqual(stream.closed, 1)
        XCTAssertTrue(disposed)
    }
}
