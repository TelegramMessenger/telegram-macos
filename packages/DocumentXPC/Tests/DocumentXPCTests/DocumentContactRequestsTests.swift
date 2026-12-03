import XCTest
@testable import DocumentXPC

final class DocumentContactRequestsTests: XCTestCase {
    private let value = DocumentContact(fields: [], organizationName: "Example", jobTitle: "", birthday: nil, givenName: "Alice")

    func testConcurrentObserversShareOneTransportWithIndependentCancellation() {
        let requests = DocumentContactRequests()
        let lock = NSLock()
        let group = DispatchGroup()
        var tokens: [DocumentCancellation] = []
        var replies: [(DocumentContact?) -> Void] = []
        var deliveries = 0
        for _ in 0..<16 {
            group.enter()
            DispatchQueue.global().async {
                let token = requests.parse(Data([1]), start: { reply in
                    lock.lock()
                    replies.append(reply)
                    lock.unlock()
                    return DocumentCancellation()
                }, rejected: { $0() }) { _ in
                    lock.lock()
                    deliveries += 1
                    lock.unlock()
                }
                lock.lock()
                tokens.append(token)
                lock.unlock()
                group.leave()
            }
        }
        XCTAssertEqual(group.wait(timeout: .now() + 2), .success)
        XCTAssertEqual(replies.count, 1)
        tokens.prefix(8).forEach { $0.cancel() }
        replies.first?(value)
        XCTAssertEqual(deliveries, 8)
        tokens.forEach { $0.cancel() }
    }

    func testRowCancellationDoesNotCancelAnOpenModalAndLastObserverCancelsTransport() {
        let requests = DocumentContactRequests()
        let transport = DocumentCancellation()
        var reply: ((DocumentContact?) -> Void)?
        let row = requests.parse(Data([1]), start: { reply = $0; return transport }, rejected: { $0() }) { _ in XCTFail("Cancelled row delivered") }
        var received: DocumentContact?
        let modal = requests.parse(Data([1]), start: { _ in XCTFail("Duplicate parse"); return DocumentCancellation() }, rejected: { $0() }) { received = $0 }
        row.cancel()
        XCTAssertFalse(transport.isCancelled)
        reply?(value)
        XCTAssertEqual(received?.givenName, "Alice")
        modal.cancel()

        let last = requests.parse(Data([2]), start: { _ in transport }, rejected: { $0() }) { _ in XCTFail("Cancelled modal delivered") }
        last.cancel()
        XCTAssertTrue(transport.isCancelled)
    }

    func testFailureCanRetryAndLateRepliesCannotReplaceCurrentPayload() {
        let requests = DocumentContactRequests()
        var replies: [(DocumentContact?) -> Void] = []
        let start: (@escaping (DocumentContact?) -> Void) -> DocumentCancellation = { replies.append($0); return DocumentCancellation() }
        let old = requests.parse(Data([1]), start: start, rejected: { $0() }) { _ in XCTFail("Cancelled request delivered") }
        old.cancel()
        var results: [DocumentContact?] = []
        let current = requests.parse(Data([1]), start: start, rejected: { $0() }) { results.append($0) }
        replies[0](value)
        XCTAssertTrue(results.isEmpty)
        replies[1](nil)
        XCTAssertEqual(results.count, 1)
        XCTAssertNil(results[0])
        let retry = requests.parse(Data([1]), start: start, rejected: { $0() }) { results.append($0) }
        replies[2](value)
        XCTAssertEqual(results.last??.givenName, "Alice")
        current.cancel()
        retry.cancel()
    }

    func testCoalescedObserverAndInputByteLimitsReleaseAfterCancellation() {
        let requests = DocumentContactRequests(maximumObservers: 2, maximumBytes: 2)
        var starts = 0
        var failures = 0
        let start: (@escaping (DocumentContact?) -> Void) -> DocumentCancellation = { _ in starts += 1; return DocumentCancellation() }
        let first = requests.parse(Data([1, 2]), start: start, rejected: { $0() }) { _ in }
        let second = requests.parse(Data([1, 2]), start: start, rejected: { $0() }) { _ in }
        let rejected = requests.parse(Data([1, 2]), start: start, rejected: { $0() }) { XCTAssertNil($0); failures += 1 }
        first.cancel()
        let oversized = requests.parse(Data([3]), start: start, rejected: { $0() }) { XCTAssertNil($0); failures += 1 }
        second.cancel()
        let admitted = requests.parse(Data([3]), start: start, rejected: { $0() }) { _ in }
        XCTAssertEqual(starts, 2)
        XCTAssertEqual(failures, 2)
        rejected.cancel()
        oversized.cancel()
        admitted.cancel()
    }

    func testDifferentPayloadsAndSynchronousCompletionRemainIndependent() {
        let requests = DocumentContactRequests()
        var starts = 0
        var deliveries = 0
        var replies: [(DocumentContact?) -> Void] = []
        let first = requests.parse(Data([1]), start: { starts += 1; replies.append($0); return DocumentCancellation() }, rejected: { $0() }) { _ in deliveries += 1 }
        let second = requests.parse(Data([2]), start: { starts += 1; $0(self.value); return DocumentCancellation() }, rejected: { $0() }) { XCTAssertEqual($0?.givenName, "Alice"); deliveries += 1 }
        XCTAssertEqual(starts, 2)
        XCTAssertEqual(deliveries, 1)
        replies[0](value)
        XCTAssertEqual(deliveries, 2)
        first.cancel()
        second.cancel()
    }

    func testTeardownCancelsPendingTransportAndReleasesObservers() {
        final class Owner {}
        var requests: DocumentContactRequests? = DocumentContactRequests()
        let transport = DocumentCancellation()
        var owner: Owner? = Owner()
        weak var released = owner
        let token = requests!.parse(Data([1]), start: { _ in transport }, rejected: { $0() }) { [owner] _ in _ = owner }
        owner = nil
        XCTAssertNotNil(released)
        requests = nil
        XCTAssertTrue(transport.isCancelled)
        XCTAssertNil(released)
        token.cancel()
    }
}
