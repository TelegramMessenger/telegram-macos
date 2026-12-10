import XCTest
import CoreGraphics
@testable import ChatUI

final class ChatHeaderInlineLayoutTests: XCTestCase {
    func testStatusWidthChangeInvalidatesThePinnedSplitWhenTheAccessoryStillDoesNotFit() {
        let available = CGRect(x: 12, y: 12, width: 555, height: 40)
        func frames(for titleWidth: CGFloat) -> ChatHeaderInlineLayout.Frames {
            .init(accessory: ChatHeaderInlineLayout.accessoryFrame(in: available, preferredTitleWidth: titleWidth, spacing: 10),
                  pinned: ChatHeaderInlineLayout.pinnedFrame(in: available, preferredTitleWidth: titleWidth, spacing: 10))
        }
        let before = frames(for: 228)
        let after = frames(for: 248)
        XCTAssertNil(before.accessory)
        XCTAssertNil(after.accessory)
        XCTAssertEqual(before.pinned?.minX, 250)
        XCTAssertEqual(after.pinned?.minX, 270)
        XCTAssertNotEqual(before, after)
        XCTAssertEqual(after, frames(for: 248))
    }

    func testAccessoryUsesTheRemainingSpaceBesideTheTitle() throws {
        let available = CGRect(x: 62, y: 12, width: 900, height: 40)
        let frame = try XCTUnwrap(ChatHeaderInlineLayout.accessoryFrame(in: available, preferredTitleWidth: 220, spacing: 10))
        XCTAssertEqual(frame, CGRect(x: 292, y: 12, width: 670, height: 40))
        XCTAssertEqual(frame.maxX, available.maxX)
    }

    func testNarrowHeaderFallsBackBeforeTheSearchFieldIsCramped() {
        let available = CGRect(x: 12, y: 12, width: 549, height: 40)
        XCTAssertNil(ChatHeaderInlineLayout.accessoryFrame(in: available, preferredTitleWidth: 220, spacing: 10))
    }

    func testExactFitReservesTheMinimumAccessoryWidth() throws {
        let available = CGRect(x: 12, y: 12, width: 550, height: 40)
        let frame = try XCTUnwrap(ChatHeaderInlineLayout.accessoryFrame(in: available, preferredTitleWidth: 220, spacing: 10))
        XCTAssertEqual(frame.width, ChatHeaderInlineLayout.minimumAccessoryWidth)
    }

    func testLongTitlesLeaveSpaceForSearch() throws {
        let frame = try XCTUnwrap(ChatHeaderInlineLayout.accessoryFrame(in: CGRect(x: 0, y: 12, width: 590, height: 40), preferredTitleWidth: 1500, spacing: 10))
        XCTAssertEqual(frame.minX, 270)
        XCTAssertEqual(frame.width, ChatHeaderInlineLayout.minimumAccessoryWidth)
    }

    func testShortTitlesKeepRoomForTheAvatarStatusAndTypingActivity() throws {
        let frame = try XCTUnwrap(ChatHeaderInlineLayout.accessoryFrame(in: CGRect(x: 0, y: 12, width: 550, height: 40), preferredTitleWidth: 20, spacing: 10))
        XCTAssertEqual(frame.minX, 230)
        XCTAssertEqual(frame.width, ChatHeaderInlineLayout.minimumAccessoryWidth)
    }

    func testResizingKeepsInlineContentInsideTheAvailableHeader() {
        for width in stride(from: CGFloat(0), through: 1800, by: 1) {
            let available = CGRect(x: 62, y: 12, width: width, height: 40)
            guard let frame = ChatHeaderInlineLayout.accessoryFrame(in: available, preferredTitleWidth: 220, spacing: 10) else {
                continue
            }
            XCTAssertGreaterThanOrEqual(frame.minX, available.minX + 220 + 10)
            XCTAssertGreaterThanOrEqual(frame.width, ChatHeaderInlineLayout.minimumAccessoryWidth)
            XCTAssertEqual(frame.maxX, available.maxX)
            XCTAssertEqual(frame.minY, available.minY)
            XCTAssertEqual(frame.height, available.height)
        }
    }

    func testPluginButtonKeepsItsPlaceBesideAnInlinePinnedMessageInWideHeaders() throws {
        let left: CGFloat = 12
        let clusterEdge: CGFloat = 1200 - 12 - 88 - 10
        let reserve = ChatHeaderInlineLayout.pluginButtonReserve(buttonWidth: 120, available: clusterEdge - left, spacing: 10)
        XCTAssertEqual(reserve, 130)
        let pinned = try XCTUnwrap(ChatHeaderInlineLayout.pinnedFrame(in: CGRect(x: left, y: 12, width: clusterEdge - reserve - left, height: 40), preferredTitleWidth: 200, spacing: 10))
        let plugin = CGRect(x: clusterEdge - 120, y: 12, width: 120, height: 40)
        XCTAssertEqual(pinned.maxX + 10, plugin.minX)
        let accessory = try XCTUnwrap(ChatHeaderInlineLayout.accessoryFrame(in: CGRect(x: left, y: 12, width: clusterEdge - reserve - left, height: 40), preferredTitleWidth: 220, spacing: 10))
        XCTAssertFalse(accessory.intersects(plugin))
    }

    func testPluginButtonHidesOnlyWhenTheTitleWouldBeCramped() {
        XCTAssertEqual(ChatHeaderInlineLayout.pluginButtonReserve(buttonWidth: 120, available: 256, spacing: 10), 130)
        XCTAssertEqual(ChatHeaderInlineLayout.pluginButtonReserve(buttonWidth: 120, available: 255, spacing: 10), 0)
    }
}
