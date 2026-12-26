import Foundation
import XCTest
@testable import ChatCompactRows
@testable import ChatUI

final class ChatDrawnRowRightToLeftStatusTests: XCTestCase {
    func testTheCheckPairKeepsItsPlaceAndWidthInARightToLeftStamp() {
        let right = ChatCompactRowGeometry.Right(date: CGSize(width: 30, height: 12), state: CGSize(width: 12, height: 10), read: CGSize(width: 12, height: 10))
        let ltr = ChatCompactRowGeometry.rightFrames(right, isIncoming: false, rightToLeft: false)
        let rtl = ChatCompactRowGeometry.rightFrames(right, isIncoming: false, rightToLeft: true)
        XCTAssertEqual(ltr.width, rtl.width)
        XCTAssertEqual(ltr.date, rtl.date)
        guard let ls = ltr.state, let lr = ltr.read, let rs = rtl.state, let rr = rtl.read else { return XCTFail() }
        XCTAssertEqual(ls.union(lr), rs.union(rr))
        XCTAssertEqual(lr.minX - ls.minX, -(rr.minX - rs.minX))
    }
}
