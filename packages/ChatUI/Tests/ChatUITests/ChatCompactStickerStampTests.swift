import AppKit
import XCTest
@testable import ChatUI

final class ChatCompactStickerStampTests: XCTestCase {
    func testFailedIconComesBeforeTheTimeOnOutgoingStamps() throws {
        let stamp = ChatCompactStickerStamp(date: CGSize(width: 44, height: 12), state: nil, read: nil, stateIsEnd: true, overlay: true,
                                            hasEffect: false, rightLead: 0, failed: CGSize(width: 14, height: 14))
        let failed = try XCTUnwrap(stamp.failed)
        let date = try XCTUnwrap(stamp.date)
        XCTAssertLessThan(failed.maxX, date.minX)
    }

    func testSendingClockStaysAfterTheTime() throws {
        let stamp = ChatCompactStickerStamp(date: CGSize(width: 44, height: 12), state: nil, read: nil, stateIsEnd: true, overlay: true,
                                            hasEffect: false, rightLead: 0, sending: true)
        let sending = try XCTUnwrap(stamp.sending)
        let date = try XCTUnwrap(stamp.date)
        XCTAssertGreaterThanOrEqual(sending.minX, date.maxX)
    }
}
