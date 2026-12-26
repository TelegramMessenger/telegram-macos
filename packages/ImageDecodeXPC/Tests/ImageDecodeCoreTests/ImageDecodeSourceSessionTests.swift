import Foundation
import ImageDecodeCore
import XCTest

final class ImageDecodeSourceSessionTests: XCTestCase {
    private struct Options: ImageDecodeSessionOptions {
        var incremental = false
        var gifSession = true
        var webPSession: Bool { !gifSession }
    }

    private final class Film: ImageDecodeSessionSource {
        let lock = NSLock()
        var retention: [ImageDecodeServiceAdmission.Ticket] = []
        let webPFrameCount: Int?
        init(webPFrameCount: Int?) { self.webPFrameCount = webPFrameCount }
        func shape(isWebP _: Bool, inputBytes: Int) -> ImageDecodeSessionShape? { ImageDecodeSessionShape(width: 1, height: 1, retainedBytes: inputBytes) }
    }

    private typealias Session = ImageDecodeSourceSession<Film, Options>
    private var now = 0.0
    private let memory = ImageDecodeOutputBudget(maximumBytes: 100)
    private lazy var pool = ImageDecodeSessionPool(memory: memory, maximumBytes: 60, expiryQueue: DispatchQueue(label: "expiry"))

    private func session(webP frameCount: Int? = nil) -> Session { Session(pool: pool, clock: { self.now }) { _, _ in Film(webPFrameCount: frameCount) } }

    private func ask(_ session: Session, _ bytes: Int = 1, webP: Bool = false) -> String {
        switch session.source(data: Data(count: bytes), options: Options(gifSession: !webP)) {
        case .ready: return "ready"
        case .busy: return "busy"
        case .invalid: return "invalid"
        }
    }

    func testASourceIsReusedUntilItIsIdleTooLong() {
        for (frameCount, lifetime) in [(nil, 120.0), (2, 5), (1, 1)] as [(Int?, Double)] {
            let session = session(webP: frameCount)
            XCTAssertEqual(ask(session, webP: frameCount != nil), "ready")
            now += lifetime - 0.1
            XCTAssertEqual(ask(session, webP: frameCount != nil), "ready")
            now += lifetime - 0.1
            XCTAssertEqual(ask(session, webP: frameCount != nil), "ready")
            XCTAssertEqual(session.creationCount, 1)
            now += lifetime
            XCTAssertEqual(ask(session, webP: frameCount != nil), "ready")
            XCTAssertEqual(session.creationCount, 2)
            XCTAssertEqual(ask(session, 2, webP: frameCount != nil), "ready")
            XCTAssertEqual(session.creationCount, 3)
        }
    }

    func testMemoryIsSharedAndGivenBack() throws {
        var first: Session? = session()
        let second = session()
        XCTAssertEqual(ask(second, 61), "invalid")
        XCTAssertEqual(ask(try XCTUnwrap(first), 60), "ready")
        XCTAssertEqual(ask(second, 41), "busy")
        XCTAssertEqual(ask(second, 40), "ready")
        XCTAssertFalse(memory.reserveBytes(1))
        first = nil
        XCTAssertEqual(ask(second, 60), "ready")
        XCTAssertTrue(memory.reserveBytes(40))
        memory.releaseBytes(40)
    }

    func testASourceThatCantBeOpenedYetIsBusyAndNotRefused() {
        var failure: ImageDecodeWorkingSet.Failure? = .busy
        let session = Session(pool: pool, clock: { self.now }) { _, _ in
            if let failure { throw failure }
            return Film(webPFrameCount: nil)
        }
        XCTAssertEqual(ask(session), "busy")
        failure = .limit
        XCTAssertEqual(ask(session), "invalid")
        XCTAssertFalse(session.isHoldingSource)
        failure = nil
        XCTAssertEqual(ask(session), "ready")
    }

    func testOnlyIdleWebPSourcesMakeRoom() {
        let films = (0 ..< 4).map { _ in session() }, playing = (0 ..< 16).map { _ in session(webP: 2) }, next = session(webP: 2)
        for film in films { XCTAssertEqual(ask(film), "ready") }
        XCTAssertEqual(ask(session()), "busy")
        for film in playing { XCTAssertEqual(ask(film, webP: true), "ready") }
        XCTAssertEqual(ask(next, webP: true), "busy")
        now += 0.9
        XCTAssertEqual(ask(playing[0], webP: true), "ready")
        now += 0.2
        XCTAssertEqual(ask(next, webP: true), "ready")
        XCTAssertTrue(playing[0].isHoldingSource)
        XCTAssertEqual(playing.filter(\.isHoldingSource).count, 15)
        XCTAssertTrue(films.allSatisfy(\.isHoldingSource))
    }

    func testAnIdleSourceIsLetGoByItsTimer() {
        let session = Session(pool: pool, clock: { ProcessInfo.processInfo.systemUptime }) { _, _ in Film(webPFrameCount: 1) }
        XCTAssertEqual(ask(session, webP: true), "ready")
        XCTAssertTrue(session.isHoldingSource)
        wait(for: [expectation(for: NSPredicate { _, _ in !session.isHoldingSource }, evaluatedWith: nil)], timeout: 10)
        XCTAssertTrue(memory.reserveBytes(100))
        memory.releaseBytes(100)
    }

    func testRequireSourceAndTimedLock() throws {
        let session = session()
        XCTAssertNil(try session.requireSource(data: Data(count: 61), options: Options()))
        let film = try XCTUnwrap(try session.requireSource(data: Data(count: 60), options: Options()))
        XCTAssertThrowsError(try self.session().requireSource(data: Data(count: 41), options: Options())) {
            XCTAssertEqual($0 as? ImageDecodeWorkingSet.Failure, .busy)
        }
        XCTAssertEqual(try film.withTimedLock(timeout: 0.05) { 42 }, 42)
        let locked = expectation(description: "locked"), release = DispatchSemaphore(value: 0)
        DispatchQueue.global().async { film.lock.lock(); locked.fulfill(); release.wait(); film.lock.unlock() }
        wait(for: [locked], timeout: 2)
        defer { release.signal() }
        XCTAssertThrowsError(try film.withTimedLock(timeout: 0.02) { 1 }) {
            XCTAssertEqual($0 as? ImageDecodeWorkingSet.Failure, .busy)
        }
    }
}
