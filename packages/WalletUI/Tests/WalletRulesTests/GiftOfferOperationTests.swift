import Foundation
import XCTest
import WalletRules

final class GiftOfferOperationTests: XCTestCase {
    func testSubmissionHoldBlocksOnlyItsAccountAndScopeUntilExpiry() throws {
        let suiteName = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        var operation = GiftOfferOperation(account: 1, scope: "gift:one", timestamp: 10, defaults: defaults)
        XCTAssertNotNil(operation)
        XCTAssertNil(GiftOfferOperation(account: 1, scope: "gift:one", timestamp: 10, defaults: defaults))
        operation?.hold(until: 20)
        operation = nil

        XCTAssertNil(GiftOfferOperation(account: 1, scope: "gift:one", timestamp: 19, defaults: defaults))
        XCTAssertNotNil(GiftOfferOperation(account: 2, scope: "gift:one", timestamp: 19, defaults: defaults))
        XCTAssertNotNil(GiftOfferOperation(account: 1, scope: "gift:two", timestamp: 19, defaults: defaults))

        let retry = try XCTUnwrap(GiftOfferOperation(account: 1, scope: "gift:one", timestamp: 20, defaults: defaults))
        retry.hold(until: 30)
        retry.finish()
        XCTAssertNotNil(GiftOfferOperation(account: 1, scope: "gift:one", timestamp: 21, defaults: defaults))
    }

    func testOnlyOneOfManySimultaneousSubmissionsStarts() throws {
        let suiteName = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let started = Started()
        DispatchQueue.concurrentPerform(iterations: 32) { _ in
            if let operation = GiftOfferOperation(account: 7, scope: suiteName, timestamp: 10, defaults: defaults) { started.add(operation) }
        }
        XCTAssertEqual(started.count, 1)
    }
}

private final class Started: @unchecked Sendable {
    private let lock = NSLock()
    private var operations: [GiftOfferOperation] = []

    var count: Int {
        lock.lock()
        defer { lock.unlock() }
        return operations.count
    }

    func add(_ operation: GiftOfferOperation) {
        lock.lock()
        defer { lock.unlock() }
        operations.append(operation)
    }
}
