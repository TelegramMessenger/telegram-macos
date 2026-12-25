import XCTest
import ChatHistoryModel
import LoomCore; import LoomUI; import PlatformServices; import LoomSignalBridge; import Colors
@testable import ChatUI

final class ChatReferenceLoadingTests: XCTestCase {
    override func setUp() { super.setUp(); UITestBootstrap.install() }

    func testPendingMissingReferenceDoesNotPretendToBeDeleted() {
        XCTAssertEqual(ChatReferenceAvailability.resolve(hasContent: false, referencesPending: true), .loading)
        XCTAssertEqual(ChatReferenceAvailability.resolve(hasContent: false, referencesPending: false), .unavailable)
    }

    func testResolvedReferenceWinsWhileAnotherReferenceIsPending() {
        XCTAssertEqual(ChatReferenceAvailability.resolve(hasContent: true, referencesPending: true), .available)
        XCTAssertEqual(ChatReferenceAvailability.resolve(hasContent: true, referencesPending: false), .available)
    }

    func testFollowUpEitherReplacesSkeletonOrReleasesTheMissingState() {
        let success = [(false, true), (true, true), (true, false)].map { ChatReferenceAvailability.resolve(hasContent: $0.0, referencesPending: $0.1) }
        let absent = [(false, true), (false, false)].map { ChatReferenceAvailability.resolve(hasContent: $0.0, referencesPending: $0.1) }
        XCTAssertEqual(success, [.loading, .available, .available])
        XCTAssertEqual(absent, [.loading, .unavailable])
    }
}
