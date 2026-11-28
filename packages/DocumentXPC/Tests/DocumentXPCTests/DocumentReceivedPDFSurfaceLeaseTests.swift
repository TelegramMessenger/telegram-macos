import XCTest
@testable import DocumentServer

final class DocumentReceivedPDFSurfaceLeaseTests: XCTestCase {
    private final class Surface {
        var inUse = false
        var onDeinit: (() -> Void)?
        deinit { onDeinit?() }
    }

    func testAcknowledgedUnusedSurfaceIsTakenExactlyOnce() {
        let lease = DocumentReceivedPDFSurfaceLease<Surface>()
        let surface = Surface()
        lease.store(surface, request: 1)
        lease.acknowledge(request: 1)
        XCTAssertTrue(lease.take { !$0.inUse } === surface)
        XCTAssertNil(lease.take { !$0.inUse })
    }

    func testWrongOrMissingAcknowledgementCannotExposeSentPixels() {
        let lease = DocumentReceivedPDFSurfaceLease<Surface>()
        let surface = Surface()
        lease.store(surface, request: 2)
        XCTAssertNil(lease.take { _ in true })
        lease.acknowledge(request: 1)
        XCTAssertNil(lease.take { _ in true })
        lease.acknowledge(request: 2)
        XCTAssertTrue(lease.take { _ in true } === surface)
    }

    func testAcknowledgedSurfaceRemainsUnavailableWhileAnImageUsesIt() {
        let lease = DocumentReceivedPDFSurfaceLease<Surface>()
        let surface = Surface()
        surface.inUse = true
        lease.store(surface, request: 1)
        lease.acknowledge(request: 1)
        XCTAssertNil(lease.take { !$0.inUse })
        surface.inUse = false
        XCTAssertTrue(lease.take { !$0.inUse } === surface)
    }

    func testReplacementDropsTheOldSurfaceAndRequiresANewAcknowledgement() {
        let lease = DocumentReceivedPDFSurfaceLease<Surface>()
        weak var old: Surface?
        autoreleasepool {
            let surface = Surface()
            old = surface
            lease.store(surface, request: 1)
            lease.acknowledge(request: 1)
            XCTAssertNotNil(old)
        }
        XCTAssertNotNil(old)
        let replacement = Surface()
        lease.store(replacement, request: 2)
        XCTAssertNil(old)
        XCTAssertNil(lease.take { _ in true })
        lease.acknowledge(request: 1)
        XCTAssertNil(lease.take { _ in true })
        lease.acknowledge(request: 2)
        XCTAssertTrue(lease.take { _ in true } === replacement)
    }

    func testIdleAndExplicitClearReleaseRetainedStorage() {
        let expired = expectation(description: "idle surface released")
        let lease = DocumentReceivedPDFSurfaceLease<Surface>(lifetime: 0.02)
        autoreleasepool {
            let surface = Surface()
            surface.onDeinit = { expired.fulfill() }
            lease.store(surface, request: 1)
        }
        wait(for: [expired], timeout: 1)
        weak var retained: Surface?
        autoreleasepool {
            let surface = Surface()
            retained = surface
            lease.store(surface, request: 2)
        }
        XCTAssertNotNil(retained)
        lease.clear()
        XCTAssertNil(retained)
        XCTAssertNil(lease.take { _ in true })
    }

    func testAStaleExpiryCannotDropAReplacement() {
        let lease = DocumentReceivedPDFSurfaceLease<Surface>(lifetime: 0.1)
        lease.store(Surface(), request: 1)
        let replacement = Surface()
        let stored = expectation(description: "replacement stored")
        DispatchQueue.global().asyncAfter(deadline: .now() + 0.07) {
            lease.store(replacement, request: 2)
            lease.acknowledge(request: 2)
            stored.fulfill()
        }
        wait(for: [stored], timeout: 1)
        let checked = expectation(description: "stale expiry passed")
        DispatchQueue.global().asyncAfter(deadline: .now() + 0.06) {
            XCTAssertTrue(lease.take { _ in true } === replacement)
            checked.fulfill()
        }
        wait(for: [checked], timeout: 1)
    }
}
