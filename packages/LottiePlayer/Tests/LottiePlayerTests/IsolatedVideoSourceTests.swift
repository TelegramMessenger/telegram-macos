import MediaDecodeXPC
import PlatformServices
import XCTest
@testable import LottiePlayer

final class IsolatedVideoSourceTests: XCTestCase {
    private let helpers = HeadlessIsolatedHelpers(), lock = NSLock()
    private let film = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".webm")
    private var commands: [MediaDecodeCommand.Kind] = []
    private var previous: PlatformServicing!

    override func setUpWithError() throws {
        previous = Platform.current
        Platform.install(Platform.headless(isolatedHelpers: helpers))
        try Data("a film".utf8).write(to: film)
    }

    override func tearDownWithError() throws {
        Platform.install(previous)
        try FileManager.default.removeItem(at: film)
    }

    private func count(_ kind: MediaDecodeCommand.Kind) -> Int { lock.withLock { commands.filter { $0 == kind }.count } }

    private static func encoded(_ reply: MediaDecodeReply) -> Data {
        #if canImport(MacVideoPixels)
        return reply.data
        #else
        return MediaDecodeFrames.message(reply).data
        #endif
    }

    private func open(busy: Int, isCancelled: @escaping () -> Bool = { false }) {
        helpers.handle(IsolatedHelper.mediaDecode.name) { [self] request, answer in
            guard let kind = MediaDecodeCommand.Kind(request.operation) else { return answer(.failure(.malformedInput)) }
            lock.withLock { commands.append(kind) }
            switch kind {
            case .open: answer(.reply(Self.encoded(MediaDecodeReply(.opened, info: [64, 48, 0, 0, 1, 1, 0, Int64(bitPattern: 1.0.bitPattern)] + Array(repeating: 0, count: 8)))))
            case .read: answer(.reply(Self.encoded(MediaDecodeReply(count(.read) > busy ? .ended : .busy))))
            default: answer(.reply(Self.encoded(MediaDecodeReply(.done))))
            }
        }
        let answered = expectation(description: "answered")
        IsolatedVideoSource.open(path: film.path, isCancelled: isCancelled) { source in
            XCTAssertNil(source)
            answered.fulfill()
        }
        wait(for: [answered], timeout: 5)
        let closed = XCTNSPredicateExpectation(predicate: NSPredicate { [self] _, _ in count(.close) == 1 }, object: nil)
        wait(for: [closed], timeout: 5)
    }

    func testWaitingThenEndDoesNotLoopOrRetainTheProducer() {
        final class Producer: WebmFrameProducer, PlatformVideoPixels {
            let width = 2, height = 2
            let released: XCTestExpectation
            init(_ released: XCTestExpectation) { self.released = released }
            deinit { released.fulfill() }
            var read = 0
            func takeFrame(loop: Bool) -> MediaDecodePrefetched<MediaDecodeVideoFrame> {
                XCTAssertFalse(loop)
                read += 1
                if read == 1 { return .waiting }
                if read == 2 { return .value(MediaDecodeVideoFrame(pixels: self, pts: .zero, duration: .zero)) }
                return .end
            }
            func bgra(width: Int, height: Int, bytesPerRow: Int, unpremultiply: Bool) -> Data? {
                Data(repeating: 7, count: height * bytesPerRow)
            }
            func setOnAvailable(_ callback: (() -> Void)?) {}
            func seek(toTimestamp time: MediaDecodeTimestamp?) { XCTFail("Unexpected rewind") }
        }
        let info = FrameSourceInfo(width: 2, height: 2, frames: nil, rate: 30, tintable: false)
        let released = expectation(description: "released")
        let session = IsolatedWebmFrameSession(source: Producer(released), info: info, data: Data(), path: nil)
        for index in 0...1 {
            let done = expectation(description: "frame")
            _ = session.render(first: index, count: 1, step: 1, width: 2, height: 2, bytesPerRow: 8) { result in
                switch (index, result) {
                case (0, .success(let batch)):
                    XCTAssertNil(batch.discoveredFrames)
                    XCTAssertFalse(batch.isLast)
                    XCTAssertEqual(batch.bytes, Data(repeating: 7, count: 16))
                case (1, .failure(let error)): XCTAssertEqual(error.reason, .invalidRequest)
                default: XCTFail("Unexpected frame result")
                }
                done.fulfill()
            }
            wait(for: [done], timeout: 5)
        }
        session.close()
        wait(for: [released], timeout: 5)
    }

    func testReopenRetriesBothRendersWhenClosingInterruptsTheSecond() {
        final class Producer: WebmFrameProducer, PlatformVideoPixels {
            let width = 2, height = 2
            var gate: DispatchSemaphore?
            func takeFrame(loop: Bool) -> MediaDecodePrefetched<MediaDecodeVideoFrame> {
                if let gate {
                    XCTAssertEqual(gate.wait(timeout: .now() + 5), .success)
                    return .failed(.closed)
                }
                return .value(MediaDecodeVideoFrame(pixels: self, pts: .zero, duration: .zero))
            }
            func bgra(width: Int, height: Int, bytesPerRow: Int, unpremultiply: Bool) -> Data? {
                Data(repeating: 7, count: height * bytesPerRow)
            }
            func setOnAvailable(_ callback: (() -> Void)?) {}
            func seek(toTimestamp time: MediaDecodeTimestamp?) { XCTFail("Unexpected rewind") }
        }
        let info = FrameSourceInfo(width: 2, height: 2, frames: nil, rate: 30, tintable: false)
        let broken = Producer(), queued = DispatchSemaphore(value: 0)
        broken.gate = queued
        let old = IsolatedWebmFrameSession(source: broken, info: info, data: Data(), path: nil)
        var next: IsolatedWebmFrameSession?
        let replies = (0...1).map { expectation(description: "frame \($0)") }
        for index in replies.indices {
            _ = old.render(first: index, count: 1, step: 1, width: 2, height: 2, bytesPerRow: 8) { result in
                guard case let .failure(error) = result, error.reason == .helperLost, error.retryable else { return XCTFail() }
                if index == 0 {
                    old.close()
                    next = IsolatedWebmFrameSession(source: Producer(), info: info, data: Data(), path: nil)
                }
                _ = next?.render(first: index, count: 1, step: 1, width: 2, height: 2, bytesPerRow: 8) { retry in
                    XCTAssertEqual(try? retry.get().bytes, Data(repeating: 7, count: 16))
                    replies[index].fulfill()
                }
            }
        }
        queued.signal()
        wait(for: replies, timeout: 5)
    }

    func testABusyHelperIsAskedForTheFirstPictureAgain() {
        open(busy: 5)
        XCTAssertEqual(count(.open), 1)
        XCTAssertGreaterThan(count(.read), 5)
    }

    func testACancelledOpenStopsAskingForTheFirstPicture() {
        open(busy: .max) { [self] in count(.read) > 3 }
        let asked = count(.read)
        XCTAssertGreaterThan(asked, 3)
        RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.3))
        XCTAssertEqual(count(.read), asked)
    }
}
