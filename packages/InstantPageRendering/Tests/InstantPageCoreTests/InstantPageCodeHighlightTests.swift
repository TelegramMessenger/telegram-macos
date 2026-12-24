import Foundation
import XCTest
@testable import InstantPageCore

private final class Owner {}

final class InstantPageCodeHighlightTests: XCTestCase {
    private let key = InstantPageCodeHighlightKey(code: "let a = 1", language: "swift")

    func testReadyResultIsDeliveredOnceAndKept() {
        let owner = Owner(), done = expectation(description: "done")
        let highlight = InstantPageCodeHighlight<String>(key: key, complete: false) { ["let"] }
        XCTAssertNil(highlight.lines)
        highlight.refresh(owner: owner) { changed in
            XCTAssertTrue(changed)
            done.fulfill()
        }
        wait(for: [done], timeout: 5)
        XCTAssertEqual(highlight.lines, ["let"])
        let again = expectation(description: "again")
        again.isInverted = true
        highlight.refresh(owner: owner) { _ in again.fulfill() }
        wait(for: [again], timeout: 0.05)
    }

    func testMissingResultIsRetriedUntilTheDelaysRunOut() {
        for (delays, succeeds, expected) in [([0.01, 0.01], true, 3), ([0.01], false, 2)] {
            let owner = Owner(), done = expectation(description: "done")
            var attempts = 0
            let highlight = InstantPageCodeHighlight<String>(key: key, complete: false, retryDelays: delays) {
                attempts += 1
                return attempts == 3 ? ["let"] : nil
            }
            highlight.refresh(owner: owner) { changed in
                XCTAssertEqual(changed, succeeds)
                done.fulfill()
            }
            wait(for: [done], timeout: 5)
            XCTAssertEqual(attempts, expected)
            XCTAssertEqual(highlight.lines, succeeds ? ["let"] : nil)
        }
    }

    func testRemovedObserverGetsNoCallbackAndStopsTheRetries() {
        let owner = Owner(), started = expectation(description: "started"), silent = expectation(description: "silent")
        silent.isInverted = true
        var attempts = 0
        let highlight = InstantPageCodeHighlight<String>(key: key, complete: false, retryDelays: [0.02, 0.02]) {
            attempts += 1
            DispatchQueue.main.async { started.fulfill() }
            return nil
        }
        highlight.refresh(owner: owner) { _ in silent.fulfill() }
        wait(for: [started], timeout: 5)
        highlight.removeObserver(owner: owner)
        wait(for: [silent], timeout: 0.1)
        XCTAssertEqual(attempts, 1)
    }

    func testOldestObserverLeavesWhenThereAreMoreThan128() {
        let owners = (0 ... 128).map { _ in Owner() }, gate = DispatchSemaphore(value: 0)
        let done = expectation(description: "done")
        done.expectedFulfillmentCount = owners.count
        let highlight = InstantPageCodeHighlight<String>(key: key, complete: false) {
            gate.wait()
            return []
        }
        var results: [Int: Bool] = [:]
        for (index, owner) in owners.enumerated() {
            highlight.refresh(owner: owner) { changed in
                results[index] = changed
                done.fulfill()
            }
        }
        gate.signal()
        wait(for: [done], timeout: 5)
        XCTAssertEqual(results.filter { !$0.value }.map(\.key), [0])
        XCTAssertEqual(results.count, owners.count)
    }
}
