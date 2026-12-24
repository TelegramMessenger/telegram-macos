import DocumentRecords
import XCTest
@testable import DocumentClientCore

final class DocumentContactPrefetchTests: XCTestCase {
    private let value = DocumentContact(fields: [], organizationName: "Example", jobTitle: "", birthday: nil, givenName: "Alice")

    func testPrefetchRowPreparationCoalescingBoundsCancellationAndWarmthLifetime() {
        let ready = expectation(description: "prefetched")
        let prefetch = DocumentContactPrefetcher()
        let preview = prefetch.prepare(message: "1", vCard: "card", parse: { _, reply in
            XCTAssertFalse(Thread.isMainThread); reply(self.value); ready.fulfill(); return DocumentCancellation()
        }, keepWarm: { XCTAssertFalse(Thread.isMainThread); return DocumentCancellation() })
        wait(for: [ready], timeout: 2)
        prefetch.queue.sync {}
        XCTAssertEqual(preview.value?.givenName, "Alice")

        let coalescing = DocumentContactPrefetcher(maximumConcurrent: 4)
        var replies: [(DocumentContact?) -> Void] = []
        let record: DocumentContactPrefetcher.Parse = { _, reply in replies.append(reply); return DocumentCancellation() }
        let first = coalescing.prepare(message: "1", vCard: "a", parse: record)
        let dup = coalescing.prepare(message: "1", vCard: "a", parse: record)
        let edited = coalescing.prepare(message: "1", vCard: "b", parse: record)
        let other = coalescing.prepare(message: "2", vCard: "a", parse: record)
        coalescing.queue.sync {}
        XCTAssertEqual(replies.count, 3)
        replies[0](value)
        coalescing.queue.sync {}
        XCTAssertNotNil(first.value); XCTAssertNotNil(dup.value); XCTAssertNil(edited.value); XCTAssertNil(other.value)

        let observerBounded = DocumentContactPrefetcher(maximumQueued: 2)
        let sharedToken = DocumentCancellation()
        var sharedReply: ((DocumentContact?) -> Void)?
        let sharedParse: DocumentContactPrefetcher.Parse = { _, completion in sharedReply = completion; return sharedToken }
        let o1 = observerBounded.prepare(message: "1", vCard: "a", parse: sharedParse); observerBounded.queue.sync {}
        let o2 = observerBounded.prepare(message: "1", vCard: "a", parse: sharedParse); observerBounded.queue.sync {}
        let o3 = observerBounded.prepare(message: "1", vCard: "a", parse: sharedParse); observerBounded.queue.sync {}
        o1.cancel(); observerBounded.queue.sync {}
        XCTAssertFalse(sharedToken.isCancelled)
        sharedReply?(value); observerBounded.queue.sync {}
        XCTAssertNotNil(o2.value); XCTAssertNil(o1.value); XCTAssertNil(o3.value)

        let bounded = DocumentContactPrefetcher(maximumConcurrent: 1, maximumQueued: 2, maximumBytes: 4)
        var tokens: [DocumentCancellation] = []
        let track: DocumentContactPrefetcher.Parse = { _, _ in let t = DocumentCancellation(); tokens.append(t); return t }
        var p1: DocumentContactPreview? = bounded.prepare(message: "1", vCard: "aa", parse: track)
        weak var released = p1
        let p2 = bounded.prepare(message: "2", vCard: "bb", parse: track)
        let p3 = bounded.prepare(message: "3", vCard: "c", parse: track)
        bounded.queue.sync {}
        XCTAssertEqual(tokens.count, 1)
        p1 = nil; bounded.queue.sync {}
        XCTAssertNil(released); XCTAssertTrue(tokens[0].isCancelled); XCTAssertEqual(tokens.count, 2)
        XCTAssertNil(p2.value); XCTAssertNil(p3.value)
        p2.cancel(); bounded.queue.sync {}
        XCTAssertTrue(tokens[1].isCancelled)

        let late = DocumentContactPrefetcher(maximumConcurrent: 1)
        var lateReplies: [(DocumentContact?) -> Void] = []
        let trackLate: DocumentContactPrefetcher.Parse = { _, reply in lateReplies.append(reply); return DocumentCancellation() }
        let old = late.prepare(message: "1", vCard: "a", parse: trackLate); late.queue.sync {}
        old.cancel()
        let current = late.prepare(message: "1", vCard: "b", parse: trackLate); late.queue.sync {}
        lateReplies[0](value)
        lateReplies[1](DocumentContact(fields: [], organizationName: String(repeating: "x", count: 1025), jobTitle: "", birthday: nil))
        late.queue.sync {}
        XCTAssertNil(old.value); XCTAssertNil(current.value)
        let recovery = late.prepare(message: "1", vCard: "b", parse: trackLate); late.queue.sync {}
        lateReplies[2](value); late.queue.sync {}
        XCTAssertNotNil(recovery.value)

        let invalid = DocumentContactPrefetcher()
        let failParse: DocumentContactPrefetcher.Parse = { _, _ in XCTFail("Invalid dispatched"); return DocumentCancellation() }
        let failWarm: () -> DocumentCancellation = { XCTFail("Invalid warmed"); return DocumentCancellation() }
        XCTAssertNil(invalid.prepare(message: "1", vCard: "", parse: failParse, keepWarm: failWarm).value)
        XCTAssertNil(invalid.prepare(message: "2", vCard: String(repeating: "a", count: DocumentLimits.maximumContactBytes + 1), parse: failParse, keepWarm: failWarm).value)
        invalid.queue.sync {}

        let lease = DocumentCancellation()
        var live: DocumentContactPreview? = prefetch.prepare(message: "9", vCard: "a", parse: { _, reply in reply(self.value); return DocumentCancellation() }, keepWarm: { lease })
        prefetch.queue.sync {}; prefetch.queue.sync {}
        XCTAssertNotNil(live?.value); XCTAssertFalse(lease.isCancelled)
        live = nil; prefetch.queue.sync {}
        XCTAssertTrue(lease.isCancelled)
    }

    func testContactRequestsCoalesceCancelRetryBoundAndReleaseOnTeardown() {
        let concurrent = DocumentContactRequests()
        let lock = NSLock(), group = DispatchGroup()
        var tokens: [DocumentCancellation] = [], replies: [(DocumentContact?) -> Void] = [], deliveries = 0
        for _ in 0 ..< 16 {
            group.enter()
            DispatchQueue.global().async {
                let token = concurrent.parse(Data([1]), start: { reply in
                    lock.lock(); replies.append(reply); lock.unlock(); return DocumentCancellation()
                }, rejected: { $0() }) { _ in lock.lock(); deliveries += 1; lock.unlock() }
                lock.lock(); tokens.append(token); lock.unlock(); group.leave()
            }
        }
        XCTAssertEqual(group.wait(timeout: .now() + 2), .success)
        XCTAssertEqual(replies.count, 1)
        tokens.prefix(8).forEach { $0.cancel() }
        replies.first?(value)
        XCTAssertEqual(deliveries, 8)
        tokens.forEach { $0.cancel() }

        let requests = DocumentContactRequests()
        let transport = DocumentCancellation()
        var reply: ((DocumentContact?) -> Void)?
        let row = requests.parse(Data([1]), start: { reply = $0; return transport }, rejected: { $0() }) { _ in XCTFail() }
        var received: DocumentContact?
        let modal = requests.parse(Data([1]), start: { _ in XCTFail(); return DocumentCancellation() }, rejected: { $0() }) { received = $0 }
        row.cancel()
        XCTAssertFalse(transport.isCancelled)
        reply?(value)
        XCTAssertEqual(received?.givenName, "Alice")
        modal.cancel()
        requests.parse(Data([2]), start: { _ in transport }, rejected: { $0() }) { _ in XCTFail() }.cancel()
        XCTAssertTrue(transport.isCancelled)

        var retryReplies: [(DocumentContact?) -> Void] = []
        let startRetry: (@escaping (DocumentContact?) -> Void) -> DocumentCancellation = { retryReplies.append($0); return DocumentCancellation() }
        requests.parse(Data([1]), start: startRetry, rejected: { $0() }) { _ in XCTFail() }.cancel()
        var results: [DocumentContact?] = []
        let current = requests.parse(Data([1]), start: startRetry, rejected: { $0() }) { results.append($0) }
        retryReplies[0](value); XCTAssertTrue(results.isEmpty)
        retryReplies[1](nil); XCTAssertEqual(results.count, 1); XCTAssertNil(results[0])
        let retry = requests.parse(Data([1]), start: startRetry, rejected: { $0() }) { results.append($0) }
        retryReplies[2](value); XCTAssertEqual(results.last??.givenName, "Alice")
        current.cancel(); retry.cancel()

        let bounded = DocumentContactRequests(maximumObservers: 2, maximumBytes: 2)
        var starts = 0, failures = 0
        let startBounded: (@escaping (DocumentContact?) -> Void) -> DocumentCancellation = { _ in starts += 1; return DocumentCancellation() }
        let b1 = bounded.parse(Data([1, 2]), start: startBounded, rejected: { $0() }) { _ in }
        let b2 = bounded.parse(Data([1, 2]), start: startBounded, rejected: { $0() }) { _ in }
        let b3 = bounded.parse(Data([1, 2]), start: startBounded, rejected: { $0() }) { XCTAssertNil($0); failures += 1 }
        b1.cancel()
        let b4 = bounded.parse(Data([3]), start: startBounded, rejected: { $0() }) { XCTAssertNil($0); failures += 1 }
        b2.cancel()
        let b5 = bounded.parse(Data([3]), start: startBounded, rejected: { $0() }) { _ in }
        XCTAssertEqual([starts, failures], [2, 2])
        [b3, b4, b5].forEach { $0.cancel() }

        var syncStarts = 0, syncDeliveries = 0, syncReplies: [(DocumentContact?) -> Void] = []
        let s1 = requests.parse(Data([1]), start: { syncStarts += 1; syncReplies.append($0); return DocumentCancellation() }, rejected: { $0() }) { _ in syncDeliveries += 1 }
        let s2 = requests.parse(Data([2]), start: { syncStarts += 1; $0(self.value); return DocumentCancellation() }, rejected: { $0() }) { XCTAssertEqual($0?.givenName, "Alice"); syncDeliveries += 1 }
        XCTAssertEqual([syncStarts, syncDeliveries], [2, 1])
        syncReplies[0](value); XCTAssertEqual(syncDeliveries, 2)
        s1.cancel(); s2.cancel()

        final class Owner {}
        var owned: DocumentContactRequests? = DocumentContactRequests()
        let teardownTransport = DocumentCancellation()
        var owner: Owner? = Owner()
        weak var weakOwner = owner
        let token = owned!.parse(Data([1]), start: { _ in teardownTransport }, rejected: { $0() }) { [owner] _ in _ = owner }
        owner = nil; XCTAssertNotNil(weakOwner)
        owned = nil; XCTAssertTrue(teardownTransport.isCancelled); XCTAssertNil(weakOwner)
        token.cancel()
    }
}
