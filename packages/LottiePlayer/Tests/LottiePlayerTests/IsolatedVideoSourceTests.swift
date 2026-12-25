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
