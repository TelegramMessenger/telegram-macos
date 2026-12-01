import XCTest
@testable import DocumentXPC

final class DocumentContactPrefetchTests: XCTestCase {
    private let value = DocumentContact(fields: [], organizationName: "Example", jobTitle: "", birthday: nil, givenName: "Alice")

    func testRowPreparationDeliversCompleteRecordBeforeOpeningAndWarmsOffMain() {
        let ready = expectation(description: "prefetched")
        let prefetch = DocumentContactPrefetcher()
        let preview = prefetch.prepare(message: "1", vCard: "card", parse: { _, reply in
            XCTAssertFalse(Thread.isMainThread)
            reply(self.value)
            ready.fulfill()
            return DocumentCancellation()
        }, keepWarm: {
            XCTAssertFalse(Thread.isMainThread)
            return DocumentCancellation()
        })
        wait(for: [ready], timeout: 2)
        prefetch.queue.sync {}
        XCTAssertEqual(preview.value?.givenName, "Alice")
    }

    func testMessageAndPayloadIdentityCoalesceOnlyMatchingRequests() {
        let prefetch = DocumentContactPrefetcher(maximumConcurrent: 4)
        var replies: [(DocumentContact?) -> Void] = []
        let parse: DocumentContactPrefetcher.Parse = { _, reply in replies.append(reply); return DocumentCancellation() }
        let first = prefetch.prepare(message: "1", vCard: "a", parse: parse)
        let duplicate = prefetch.prepare(message: "1", vCard: "a", parse: parse)
        let edited = prefetch.prepare(message: "1", vCard: "b", parse: parse)
        let other = prefetch.prepare(message: "2", vCard: "a", parse: parse)
        prefetch.queue.sync {}
        XCTAssertEqual(replies.count, 3)
        replies[0](value)
        prefetch.queue.sync {}
        XCTAssertNotNil(first.value)
        XCTAssertNotNil(duplicate.value)
        XCTAssertNil(edited.value)
        XCTAssertNil(other.value)
    }

    func testCoalescedObserversAreBoundedAndReuseDoesNotCancelAnotherRow() {
        let prefetch = DocumentContactPrefetcher(maximumQueued: 2)
        let token = DocumentCancellation()
        var reply: ((DocumentContact?) -> Void)?
        let parse: DocumentContactPrefetcher.Parse = { _, completion in reply = completion; return token }
        let first = prefetch.prepare(message: "1", vCard: "a", parse: parse)
        prefetch.queue.sync {}
        let second = prefetch.prepare(message: "1", vCard: "a", parse: parse)
        prefetch.queue.sync {}
        let rejected = prefetch.prepare(message: "1", vCard: "a", parse: parse)
        prefetch.queue.sync {}
        first.cancel()
        prefetch.queue.sync {}
        XCTAssertFalse(token.isCancelled)
        reply?(value)
        prefetch.queue.sync {}
        XCTAssertNotNil(second.value)
        XCTAssertNil(first.value)
        XCTAssertNil(rejected.value)
    }

    func testConcurrencyQueueAndByteBoundsAndCancellationOnReuse() {
        let prefetch = DocumentContactPrefetcher(maximumConcurrent: 1, maximumQueued: 2, maximumBytes: 4)
        var tokens: [DocumentCancellation] = []
        let parse: DocumentContactPrefetcher.Parse = { _, _ in
            let token = DocumentCancellation()
            tokens.append(token)
            return token
        }
        var first: DocumentContactPreview? = prefetch.prepare(message: "1", vCard: "aa", parse: parse)
        weak var released = first
        let second = prefetch.prepare(message: "2", vCard: "bb", parse: parse)
        let rejected = prefetch.prepare(message: "3", vCard: "c", parse: parse)
        prefetch.queue.sync {}
        XCTAssertEqual(tokens.count, 1)
        first = nil
        prefetch.queue.sync {}
        XCTAssertNil(released)
        XCTAssertTrue(tokens[0].isCancelled)
        XCTAssertEqual(tokens.count, 2)
        XCTAssertNil(second.value)
        XCTAssertNil(rejected.value)
        second.cancel()
        prefetch.queue.sync {}
        XCTAssertTrue(tokens[1].isCancelled)
    }

    func testLateInvalidAndFailedRepliesCannotPopulateOrResurrectAReusedRow() {
        let prefetch = DocumentContactPrefetcher(maximumConcurrent: 1)
        var replies: [(DocumentContact?) -> Void] = []
        let parse: DocumentContactPrefetcher.Parse = { _, reply in replies.append(reply); return DocumentCancellation() }
        let old = prefetch.prepare(message: "1", vCard: "a", parse: parse)
        prefetch.queue.sync {}
        old.cancel()
        let current = prefetch.prepare(message: "1", vCard: "b", parse: parse)
        prefetch.queue.sync {}
        replies[0](value)
        let invalid = DocumentContact(fields: [], organizationName: String(repeating: "x", count: 1025), jobTitle: "", birthday: nil)
        replies[1](invalid)
        prefetch.queue.sync {}
        XCTAssertNil(old.value)
        XCTAssertNil(current.value)
        let recovery = prefetch.prepare(message: "1", vCard: "b", parse: parse)
        prefetch.queue.sync {}
        replies[2](value)
        prefetch.queue.sync {}
        XCTAssertNotNil(recovery.value)
    }

    func testOversizedOrEmptyInputsDoNotDispatchOrWarm() {
        let prefetch = DocumentContactPrefetcher()
        let parse: DocumentContactPrefetcher.Parse = { _, _ in XCTFail("Invalid input dispatched"); return DocumentCancellation() }
        let warm: () -> DocumentCancellation = { XCTFail("Invalid input warmed"); return DocumentCancellation() }
        let empty = prefetch.prepare(message: "1", vCard: "", parse: parse, keepWarm: warm)
        let oversized = prefetch.prepare(message: "2", vCard: String(repeating: "a", count: DocumentLimits.maximumContactBytes + 1), parse: parse, keepWarm: warm)
        prefetch.queue.sync {}
        XCTAssertNil(empty.value)
        XCTAssertNil(oversized.value)
    }

    func testWarmthLivesWithDisplayedRowAfterReplyAndReleasesOnDestruction() {
        let prefetch = DocumentContactPrefetcher()
        let lease = DocumentCancellation()
        var preview: DocumentContactPreview? = prefetch.prepare(message: "1", vCard: "a", parse: { _, reply in reply(self.value); return DocumentCancellation() }, keepWarm: { lease })
        prefetch.queue.sync {}
        prefetch.queue.sync {}
        XCTAssertNotNil(preview?.value)
        XCTAssertFalse(lease.isCancelled)
        preview = nil
        prefetch.queue.sync {}
        XCTAssertTrue(lease.isCancelled)
    }
}
