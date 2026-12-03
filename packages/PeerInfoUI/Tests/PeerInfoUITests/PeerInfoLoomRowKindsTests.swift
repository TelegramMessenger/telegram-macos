import XCTest
@testable import PeerInfoUI

final class PeerInfoLoomRowKindsTests: XCTestCase {
    func testAllCoversEveryKind() {
        XCTAssertEqual(PeerInfoLoomRowKinds.all.rawValue.nonzeroBitCount, 19)
        XCTAssertTrue(PeerInfoLoomRowKinds.all.contains(.agent))
        XCTAssertTrue(PeerInfoLoomRowKinds.all.contains(.editPeers))
    }
}
