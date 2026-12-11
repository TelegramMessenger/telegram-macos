import XCTest
@testable import ChatListUI

final class ChatListOpenAppsPlacementTests: XCTestCase {
    private func placement(width: CGFloat = 320, inset: CGFloat, searchRowY: CGFloat = 50) -> ChatListOpenAppsPlacement {
        ChatListOpenAppsPlacement(containerWidth: width, windowButtonsInset: inset, titleRowHeight: 50, searchRowY: searchRowY, searchHeight: 30)
    }

    func testFreeLeadingEdgePutsButtonInTitleRowCentredVertically() {
        let result = placement(inset: 0)
        XCTAssertTrue(result.inTitleRow)
        XCTAssertEqual(result.frame, CGRect(x: 10, y: 10, width: 30, height: 30))
        XCTAssertEqual(result.titleLeadingReserve, 48)
        XCTAssertNil(result.searchTrailingReserve)
    }

    func testWindowButtonsOverHeaderPutsButtonInSearchRowUnderCompose() {
        let result = placement(width: 320, inset: 72, searchRowY: 112)
        let composeCentreX: CGFloat = 320 - 14 - 15
        XCTAssertFalse(result.inTitleRow)
        XCTAssertEqual(result.frame.midX, composeCentreX)
        XCTAssertEqual(result.frame.midY, 112 + 15)
        XCTAssertEqual(result.titleLeadingReserve, 0)
        XCTAssertEqual(result.searchTrailingReserve, 54)
    }

    func testCustomSizeAndTrailingInsetReserveSpaceForSearch() {
        let result = ChatListOpenAppsPlacement(containerWidth: 320, windowButtonsInset: 72, titleRowHeight: 50, searchRowY: 60, searchHeight: 32, side: 24, trailing: 5)
        XCTAssertEqual(result.frame, CGRect(x: 291, y: 64, width: 24, height: 24))
        XCTAssertEqual(result.searchTrailingReserve, 39)
    }

    func testButtonCentreFollowsContainerWidth() {
        XCTAssertEqual(placement(width: 400, inset: 72).frame.midX, 400 - 29)
    }
}
