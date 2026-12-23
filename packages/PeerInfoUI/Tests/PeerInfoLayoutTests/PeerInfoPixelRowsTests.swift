import Foundation
import XCTest
@testable import PeerInfoLayout

final class PeerInfoPixelRowsTests: XCTestCase {
    func testPixelRowsAreReversedWithoutChangingTheirBytes() {
        XCTAssertEqual(PeerInfoPixelRows.reversed(Data([1, 2, 3, 4, 5, 6]), rowBytes: 2), Data([5, 6, 3, 4, 1, 2]))
        XCTAssertEqual(PeerInfoPixelRows.reversed(Data([9, 1, 2, 3, 4]).dropFirst(), rowBytes: 2), Data([3, 4, 1, 2]))
        XCTAssertEqual(PeerInfoPixelRows.reversed(Data([1, 2, 3]), rowBytes: 2), Data([1, 2, 3]))
        XCTAssertEqual(PeerInfoPixelRows.reversed(Data(), rowBytes: 0), Data())
    }
}
