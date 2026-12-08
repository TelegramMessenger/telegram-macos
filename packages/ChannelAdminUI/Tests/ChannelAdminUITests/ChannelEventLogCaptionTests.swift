import XCTest
import AppKit
import TGUIKit
import TelegramUtils
@testable import ChannelAdminUI

final class ChannelEventLogCaptionTests: XCTestCase {
    func testCompactLayoutDropsTheCursorAttributeSoTheRowCanBeDrawn() {
        LinkHooks.install(.init(
            callbackLink: { link, _ in link },
            globalLinkExecutor: { TextViewInteractions() },
            openExternalLink: { _, _ in },
            markdownLink: { $0 },
            externalLink: { link, _ in link },
            linkPayload: { $0 as? String },
            detectLinks: { _, _ in }
        ))
        let source = NSMutableAttributedString(string: "Banned Bob (@bob)")
        source.addAttribute(.link, value: "bob", range: NSRange(location: 12, length: 4))
        source.addAttribute(.cursor, value: NSCursor.pointingHand, range: NSRange(location: 12, length: 4))
        let layout = ChannelEventLogCaption(source).compactLayout()
        var keys: Set<String> = []
        layout.attributedString.enumerateAttributes(in: NSRange(location: 0, length: layout.attributedString.length)) { attributes, _, _ in
            for key in attributes.keys { keys.insert(key.rawValue) }
        }
        XCTAssertFalse(keys.contains(NSAttributedString.Key.cursor.rawValue))
        XCTAssertTrue(keys.contains(NSAttributedString.Key.link.rawValue))
    }
}
