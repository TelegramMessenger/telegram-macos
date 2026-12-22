import XCTest
@_spi(CompilerService) import LoomCompilerContract

private struct Stopped: Error {}

private final class FakeTransport: LoomCompilerTransport {
    var available = true
    var invalidations = 0
    var fail: (Error) -> Void = { _ in }
    var disconnect: () -> Void = {}

    func start(onInvalidation: @escaping () -> Void) { disconnect = onInvalidation }
    func remote(onError: @escaping (Error) -> Void) -> FakeTransport? {
        fail = onError
        return available ? self : nil
    }
    func invalidate() { invalidations += 1 }
}

final class LoomCompilerConnectionTests: XCTestCase {
    private var time = Date(timeIntervalSinceReferenceDate: 1000)
    private var created: [FakeTransport] = []
    private var available = true

    private func makeConnection() -> LoomCompilerConnection<FakeTransport> {
        let connection = LoomCompilerConnection(cooldown: 10) { [unowned self] () -> FakeTransport in
            let transport = FakeTransport()
            transport.available = available
            created.append(transport)
            return transport
        }
        connection.now = { [unowned self] in time }
        return connection
    }

    private func request(_ connection: LoomCompilerConnection<FakeTransport>, timeout: TimeInterval = 5, send: (FakeTransport, LoomCompilerReply<String>) -> Void = { $1.resolve("ok") }) -> Result<String, LoomCompilerRequestFailure> {
        return connection.request(timeout: timeout, onError: { _ in "stopped" }, send: send)
    }

    private func pending(_ connection: LoomCompilerConnection<FakeTransport>, timeout: TimeInterval) -> () -> Result<String, LoomCompilerRequestFailure>? {
        let sent = DispatchSemaphore(value: 0), done = DispatchSemaphore(value: 0)
        var result: Result<String, LoomCompilerRequestFailure>?
        DispatchQueue.global().async {
            result = self.request(connection, timeout: timeout) { _, _ in sent.signal() }
            done.signal()
        }
        XCTAssertEqual(sent.wait(timeout: .now() + 5), .success)
        return { done.wait(timeout: .now() + 5) == .success ? result : nil }
    }

    func testInitialFailureReachesTheCaller() {
        available = false
        let connection = makeConnection()
        XCTAssertEqual(request(connection) { _, _ in XCTFail("sent without a remote") }, .failure(.unavailable))
        created[0].available = true
        XCTAssertEqual(request(connection) { transport, _ in transport.fail(Stopped()) }, .success("stopped"))
        XCTAssertEqual(request(connection), .success("ok"))
        XCTAssertEqual(created.count, 1)
    }

    func testEarlyDisconnectCoolsDownBeforeTheReplacement() {
        let connection = makeConnection()
        XCTAssertEqual(request(connection), .success("ok"))
        created[0].disconnect()
        time += 9.9
        XCTAssertEqual(request(connection) { _, _ in XCTFail("sent while cooling down") }, .failure(.coolingDown))
        XCTAssertEqual(created.count, 1)
        time += 0.1
        XCTAssertEqual(request(connection), .success("ok"))
        XCTAssertEqual(created.count, 2)
        XCTAssertEqual(created.map(\.invalidations), [1, 0])
    }

    func testLateFailureOfTheOldConnectionKeepsTheReplacement() {
        let connection = makeConnection()
        let old = pending(connection, timeout: 5)
        let fail = created[0].fail
        time += 11
        created[0].disconnect()
        XCTAssertEqual(request(connection), .success("ok"))
        fail(Stopped())
        created[0].disconnect()
        XCTAssertEqual(old(), .success("stopped"))
        XCTAssertEqual(request(connection), .success("ok"))
        XCTAssertEqual(created.map(\.invalidations), [1, 0])
    }

    func testLateTimeoutOfTheOldConnectionKeepsTheReplacement() {
        let connection = makeConnection()
        let old = pending(connection, timeout: 0.3)
        time += 11
        created[0].disconnect()
        XCTAssertEqual(request(connection), .success("ok"))
        XCTAssertEqual(old(), .failure(.timedOut))
        XCTAssertEqual(request(connection), .success("ok"))
        XCTAssertEqual(created.map(\.invalidations), [1, 0])
    }

    func testTimeoutDropsTheConnectionAndCoolsDown() {
        let connection = makeConnection()
        XCTAssertEqual(request(connection), .success("ok"))
        time += 60
        XCTAssertEqual(request(connection, timeout: 0.01) { _, _ in }, .failure(.timedOut))
        XCTAssertEqual(created[0].invalidations, 1)
        XCTAssertEqual(request(connection), .failure(.coolingDown))
        time += 10
        XCTAssertEqual(request(connection), .success("ok"))
        XCTAssertEqual(created.count, 2)
    }

    func testRequestCompletesOnce() {
        let connection = makeConnection()
        let result = request(connection) { transport, reply in
            reply.resolve("first")
            reply.resolve("second")
            transport.fail(Stopped())
        }
        XCTAssertEqual(result, .success("first"))
        XCTAssertEqual(request(connection), .success("ok"))
        XCTAssertEqual(created.count, 1)
    }

    func testMalformedRepliesAreRefused() {
        let bytes = Data([1])
        func response(_ document: Data?, _ map: Data?, _ warnings: Data? = nil, _ message: String? = nil, _ line: Int32 = 0, _ column: Int32 = 0) -> LoomCompilerResponse {
            return LoomCompilerResponse(document: document, sourceMap: map, warnings: warnings, message: message, line: line, column: column)
        }
        XCTAssertEqual(response(bytes, bytes, bytes), .compiled(document: bytes, sourceMap: bytes, warnings: bytes))
        XCTAssertEqual(response(nil, nil, nil, "bad", -1, 3), .failed(message: "bad", line: 0, column: 3))
        XCTAssertEqual(response(nil, nil), .failed(message: "compile failed", line: 0, column: 0))
        for malformed in [response(bytes, nil), response(nil, bytes), response(nil, nil, bytes), response(bytes, bytes, nil, "bad"), response(bytes, bytes, nil, nil, 1), response(bytes, bytes, nil, nil, 0, 1)] {
            XCTAssertEqual(malformed, .malformed)
        }
    }

    func testReleasingTheConnectionInvalidatesTheTransport() {
        var connection: LoomCompilerConnection<FakeTransport>? = makeConnection()
        XCTAssertEqual(connection.map { request($0) }, .success("ok"))
        connection = nil
        XCTAssertEqual(created[0].invalidations, 1)
    }
}
