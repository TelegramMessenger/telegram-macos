import Foundation
import Postbox
import TelegramCore
@testable import TelegramUtils
import XCTest

final class PeerIdRangeTests: XCTestCase {
    func testOnlyNumbersThatAPeerIdKeepsAreTaken() {
        for id: Int64 in [0, 1, Int64(Int32.min), 4294967296, 0x00ffffffffffffff] {
            XCTAssertEqual(PeerId._optionalInternalFromInt64Value(id)?._internalGetInt64Value(), id)
        }
        for id: Int64 in [Int64(Int32.min) - 1, 0x0100000000000000, .max, .min] {
            XCTAssertNil(PeerId._optionalInternalFromInt64Value(id))
        }
    }
}
