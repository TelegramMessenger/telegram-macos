@testable import AudioDecodeCore
import Foundation
import XCTest

private final class FakeTransport: AudioDecodeTransport {
    var ids: [UUID] = []
    var invalidations = 0
    private(set) var fail: () -> Void = {}

    func start(onFailure: @escaping () -> Void) { fail = onFailure }
    func invalidate() { invalidations += 1 }
}

final class AudioDecodeRequestsTests: XCTestCase {
    private var transports: [FakeTransport] = []
    private var results: [String: [Result<Data, AudioDecodeClientError>]] = [:]
    private let payload = Data([1, 2, 3])

    private func makeRequests(maximumRequests: Int = 8, maximumBytes: Int = 100) -> AudioDecodeRequests<FakeTransport> {
        AudioDecodeRequests(maximumRequests: maximumRequests, maximumBytes: maximumBytes) { [unowned self] in
            transports.append(FakeTransport())
            return transports[transports.count - 1]
        }
    }

    @discardableResult
    private func begin(_ name: String, on requests: AudioDecodeRequests<FakeTransport>, timeout: TimeInterval = 60, sends: Bool = true,
                       finished: XCTestExpectation? = nil) -> UUID? {
        var sent: UUID?
        requests.begin(timeout: timeout, completion: { [unowned self] in
            results[name, default: []].append($0)
            finished?.fulfill()
        }) { transport, id in
            transport.ids.append(id)
            sent = id
            return sends
        }
        requests.queue.sync {}
        return sent
    }

    func testLateReplyAfterATimeoutIsIgnoredAndTheNextRequestSucceeds() throws {
        let requests = makeRequests()
        let timedOut = expectation(description: "timed out")
        let late = try XCTUnwrap(begin("late", on: requests, timeout: 0.2, finished: timedOut))
        XCTAssertTrue(requests.queue.sync { requests.reserve(60, for: late) })
        wait(for: [timedOut], timeout: 5)
        requests.queue.sync {
            XCTAssertFalse(requests.isPending(late))
            XCTAssertFalse(requests.reserve(60, for: late))
            requests.finish(late, .success(payload))
            XCTAssertEqual(requests.reservedBytes, 0)
        }
        XCTAssertEqual(results["late"], [.failure(.timeout)])
        XCTAssertEqual(transports[0].invalidations, 1)
        let next = try XCTUnwrap(begin("next", on: requests))
        requests.queue.sync { requests.finish(next, .success(payload)) }
        XCTAssertEqual(results["next"], [.success(payload)])
        XCTAssertEqual(transports.count, 2)
    }

    func testInvalidationFailsEveryRequestOfThatConnectionOnce() throws {
        let requests = makeRequests()
        let first = try XCTUnwrap(begin("first", on: requests)), second = try XCTUnwrap(begin("second", on: requests))
        XCTAssertEqual(transports.count, 1)
        requests.queue.sync {
            XCTAssertTrue(requests.reserve(40, for: first))
            XCTAssertTrue(requests.reserve(50, for: second))
        }
        transports[0].fail()
        requests.queue.sync { XCTAssertEqual(requests.reservedBytes, 0) }
        XCTAssertEqual(results, ["first": [.failure(.connection)], "second": [.failure(.connection)]])

        let replacement = try XCTUnwrap(begin("replacement", on: requests))
        requests.queue.sync { XCTAssertTrue(requests.reserve(70, for: replacement)) }
        transports[0].fail()
        requests.queue.sync {
            requests.finish(first, .success(payload))
            XCTAssertTrue(requests.isPending(replacement))
            XCTAssertEqual(requests.reservedBytes, 70)
            XCTAssertTrue(requests.transport === transports[1])
            requests.finish(replacement, .success(payload))
            XCTAssertEqual(requests.reservedBytes, 0)
        }
        XCTAssertEqual(results["first"], [.failure(.connection)])
        XCTAssertEqual(results["replacement"], [.success(payload)])
        XCTAssertEqual(transports[1].invalidations, 0)
    }

    func testReservationsStayWithinTheByteLimitAndAreReleasedOnce() throws {
        let requests = makeRequests()
        let first = try XCTUnwrap(begin("first", on: requests)), second = try XCTUnwrap(begin("second", on: requests))
        requests.queue.sync {
            XCTAssertTrue(requests.reserve(60, for: first))
            XCTAssertFalse(requests.reserve(10, for: first))
            XCTAssertFalse(requests.reserve(41, for: second))
            XCTAssertTrue(requests.reserve(40, for: second))
            requests.finish(first, .success(payload))
            requests.finish(first, .success(payload))
            XCTAssertEqual(requests.reservedBytes, 40)
            requests.finish(second, .failure(.invalidReply))
            XCTAssertEqual(requests.reservedBytes, 0)
        }
        XCTAssertEqual(results, ["first": [.success(payload)], "second": [.failure(.invalidReply)]])
    }

    func testRequestLimitAndAFailedSend() throws {
        let requests = makeRequests(maximumRequests: 1)
        let first = try XCTUnwrap(begin("first", on: requests))
        XCTAssertNil(begin("busy", on: requests))
        XCTAssertEqual(results["busy"], [.failure(.rejected(.busy))])
        requests.queue.sync { requests.finish(first, .success(payload)) }
        begin("unsent", on: requests, sends: false)
        XCTAssertEqual(results["unsent"], [.failure(.connection)])
        XCTAssertEqual(transports.map(\.invalidations), [1])
    }

    func testIdleReleaseWaitsForPendingRequests() throws {
        let requests = makeRequests()
        requests.idleTimeout = 0
        let first = try XCTUnwrap(begin("first", on: requests)), second = try XCTUnwrap(begin("second", on: requests))
        requests.queue.sync { requests.finish(first, .success(payload)) }
        Thread.sleep(forTimeInterval: 0.05)
        XCTAssertEqual(requests.queue.sync { transports[0].invalidations }, 0)
        requests.queue.sync { requests.finish(second, .success(payload)) }
        let deadline = Date().addingTimeInterval(5)
        while requests.queue.sync(execute: { requests.transport != nil }), Date() < deadline { Thread.sleep(forTimeInterval: 0.01) }
        XCTAssertEqual(requests.queue.sync { transports[0].invalidations }, 1)
    }

    func testReleaseFailsPendingRequests() {
        var requests: AudioDecodeRequests<FakeTransport>? = makeRequests()
        requests.map { _ = begin("pending", on: $0) }
        requests = nil
        XCTAssertEqual(results["pending"], [.failure(.connection)])
        XCTAssertEqual(transports[0].invalidations, 1)
    }
}
