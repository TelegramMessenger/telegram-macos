import Foundation
import LoomUI
import TelegramCore
import TelegramTheme
import XCTest
@testable import ChatUI

final class ChatRichDraftScrollTests: XCTestCase {
    func testTheReadOnlyDraftScrollsBetweenItsInsets() throws {
        UITestBootstrap.install()
        let preview = try XCTUnwrap(ChatReadOnlyRichDraftMount()), root = preview.screen.view
        func update(_ count: Int) -> CGFloat {
            let blocks = (1 ... count).map { InstantPageBlock.paragraph(.plain("Paragraph \($0)")) }
            return preview.update(instantPage: InstantPage(blocks: blocks, media: [:], isComplete: true, rtl: false, url: "", views: nil), width: 320, chatInteraction: nil, theme: theme)
        }
        XCTAssertLessThan(update(2), 100)
        XCTAssertEqual(update(30), 180)
        root.frame = CGRect(x: 0, y: 0, width: 320, height: 180)
        root.layoutSubtreeIfNeeded()
        let scroll = try XCTUnwrap(root.element(withId: "rich-draft-readonly-scroll")), page = preview.pageView.view
        XCTAssertEqual(page.convert(CGPoint.zero, to: root).y, 9, accuracy: 0.5)
        root.scroll(scroll, toOffset: 5000, animated: false)
        root.layoutSubtreeIfNeeded()
        XCTAssertEqual(page.convert(CGPoint(x: 0, y: page.bounds.height), to: root).y, 171, accuracy: 12)
    }
}
