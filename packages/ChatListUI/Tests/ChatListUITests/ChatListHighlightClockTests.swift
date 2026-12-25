import Foundation
import LoomCore
import PlatformServices
import XCTest
@testable import ChatListUI

final class ChatListHighlightClockTests: XCTestCase {
    func testTheTravellingHighlightMovesOnEveryFrameOfAFastDisplay() {
        let overlay = ChatListFolderDropOverlay(frame: CGRect(x: 0, y: 0, width: 80, height: 800), theme: .light)
        let highlight = ChatListFolderDropHighlight(overlay: overlay)
        highlight.seed(CGRect(x: 0, y: 20, width: 80, height: 60), filterId: 1)
        highlight.move(to: CGRect(x: 0, y: 660, width: 80, height: 60), filterId: 2, neutral: false)
        XCTAssertGreaterThan(highlight.remaining, 0)
        XCTAssertLessThanOrEqual(highlight.remaining, 0.7)
        let start = PlatformClock.now
        let positions = (1 ... 48).map { frame in
            while PlatformClock.now - start < Double(frame) / 144 {}
            return highlight.visibleFrame.minY
        }
        let still = zip(positions, positions.dropFirst()).filter { $0 == $1 && $0 != 660 }.count
        XCTAssertLessThan(still, 5, "\(still) of 47 frames repeat the one before")
        XCTAssertGreaterThan(positions.last ?? 0, 20)
        overlay.detach()
    }

    func testTravellingHighlightSeedsRetargetsAndReturnsWithoutRestart() throws {
        let overlay = ChatListFolderDropOverlay(frame: CGRect(x: 0, y: 0, width: 80, height: 800), theme: .light)
        let highlight = ChatListFolderDropHighlight(overlay: overlay)
        let first = CGRect(x: 0, y: 20, width: 80, height: 60)
        let far = CGRect(x: 0, y: 660, width: 80, height: 60)
        func band() -> Value? { overlay.runtime.value(of: "band") }
        func frame() -> CGRect { ChatListSlots(band() ?? .null).rect("frame") }
        highlight.seed(first, filterId: 1)
        XCTAssertEqual(frame(), first)
        highlight.move(to: far, filterId: 2, neutral: false)
        XCTAssertEqual(frame(), far)
        XCTAssertEqual(ChatListSlots(band()).number("duration"), 0.7, accuracy: 0.001)
        let y = try XCTUnwrap(ChatListSlots(ChatListSlots(band()).fields["tracks"]).fields["y"]?.asList)
        XCTAssertEqual(y.count, 31)
        XCTAssertEqual((y.first?.asDouble ?? 0) + far.minY, first.minY, accuracy: 0.001)
        XCTAssertEqual(y.last?.asDouble ?? 1, 0, accuracy: 0.001)
        let remaining = highlight.remaining
        highlight.move(to: far, filterId: 2, neutral: false)
        XCTAssertLessThanOrEqual(highlight.remaining, remaining)
        highlight.move(to: CGRect(x: 0, y: 300, width: 80, height: 60), filterId: 3, neutral: true)
        XCTAssertEqual(overlay.runtime.value(of: "tone"), [.int(0), .int(1)])
        highlight.move(to: first, filterId: 1, neutral: false, settling: true)
        XCTAssertEqual(frame(), first)
        XCTAssertEqual(overlay.runtime.value(of: "tone"), [.int(1), .int(0)])
        highlight.remove()
        XCTAssertEqual(band(), .null)
    }
}
