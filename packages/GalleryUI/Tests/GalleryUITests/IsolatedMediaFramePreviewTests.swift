import MediaDecodeXPC
import SwiftSignalKit
import XCTest
@testable import GalleryUI

final class IsolatedMediaFramePreviewTests: XCTestCase {
    private final class Stream: IsolatedMediaPreviewStream {
        let info = MediaDecodeInfo(wire: MediaDecodeWire.encode([16, 16, 0, 0, 1, 1, 0, Int64(bitPattern: 1.0.bitPattern)]))!
        var timestamps: [Double] = []
        var reply: (@escaping (Bool) -> Void) -> Void = { $0(true) }
        var result: Result<MediaDecodeOutput?, MediaDecodeError> = .success(nil)
        var reads = 0

        func seek(toSeconds seconds: Double, preferredTimescale: Int32, completion: @escaping (Bool) -> Void) {
            XCTAssertEqual(preferredTimescale, 1_000_000)
            timestamps.append(seconds)
            reply(completion)
        }

        func read(completion: @escaping (Result<MediaDecodeOutput?, MediaDecodeError>) -> Void) {
            reads += 1
            completion(result)
        }

        func close() {}
    }

    private func source(_ stream: Stream) -> IsolatedMediaFramePreviewSource {
        IsolatedMediaFramePreviewSource(queue: Queue(name: "test-frame-preview")) { complete in
            complete(.success(stream))
            return EmptyDisposable
        }
    }

    private func request(_ time: Double, from source: IsolatedMediaFramePreviewSource) {
        let done = expectation(description: "preview at \(time)")
        let disposable = source.takeFrame(at: time).start(completed: { done.fulfill() })
        wait(for: [done], timeout: 3)
        disposable.dispose()
        withExtendedLifetime(source) {}
    }

    func testFiniteSecondsAndTerminalReadFailure() {
        let stream = Stream()
        let preview = source(stream)
        for time in [-3.0, 1.234567, .nan, .infinity] { request(time, from: preview) }
        XCTAssertEqual(stream.timestamps, [0, 1.234567])
        XCTAssertEqual(stream.reads, 2)
        stream.result = .failure(.rejected)
        request(3, from: preview)
        request(4, from: preview)
        XCTAssertEqual(stream.timestamps, [0, 1.234567, 3])
        XCTAssertEqual(stream.reads, 3)
    }

    func testCancelledAndRejectedSeeksDoNotRead() throws {
        let stream = Stream()
        let preview = source(stream)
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
}
