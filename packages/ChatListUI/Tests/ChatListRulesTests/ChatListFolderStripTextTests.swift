import PlatformServices
import XCTest
@testable import ChatListRules

final class ChatListFolderStripTextTests: XCTestCase {
    private let text = ChatListFolderStripText()
    func testAppearanceRevisionFollowsTheColors() {
        let red = PlatformColor(red: 1, green: 0, blue: 0, alpha: 1), blue = PlatformColor(red: 0, green: 0, blue: 1, alpha: 1)
        let first = text.appearanceRevision(colors: [red, blue], family: "system")
        XCTAssertEqual(text.appearanceRevision(colors: [red, blue], family: "system"), first)
        let swapped = text.appearanceRevision(colors: [blue, red], family: "system")
        XCTAssertNotEqual(swapped, first)
        XCTAssertNotEqual(text.appearanceRevision(colors: [blue, red], family: "serif"), swapped)
    }
}
