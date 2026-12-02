import AppKit
import InputView
import LoomCore
import Postbox
import TGUIKit
import XCTest
@testable import StarsUI

final class StarGiftOriginalDetailsFooterTests: XCTestCase {
    override class func setUp() {
        super.setUp()
        EnglishCatalog.install()
    }

    func testOriginalDetailsFooterHostsGiftLinksAndMessageEntities() throws {
        let text = NSMutableAttributedString(
            string: "From Alice to ليلى\nA 🎁 with a spoiler\nQuoted gift note\nMention Dana and open the gift page\nlet gift = 1",
            attributes: [.font: NSFont.systemFont(ofSize: 13), .foregroundColor: NSColor.labelColor]
        )
        let string = text.string as NSString
        let sender = PeerId(namespace: ._internalFromInt32Value(0), id: ._internalFromInt64Value(1))
        let recipient = PeerId(namespace: ._internalFromInt32Value(0), id: ._internalFromInt64Value(2))
        text.addAttribute(.link, value: sender, range: string.range(of: "Alice"))
        text.addAttribute(.link, value: recipient, range: string.range(of: "ليلى"))
        text.addAttribute(TextInputAttributes.spoiler, value: true, range: string.range(of: "spoiler"))
        text.addAttribute(TextInputAttributes.formattedDate,
                          value: TextViewFormattedDateData(text: "A", date: 0),
                          range: string.range(of: "A 🎁"))
        text.addAttribute(TextInputAttributes.quote,
                          value: TextViewBlockQuoteData(id: 1, colors: .init(main: .systemBlue)),
                          range: string.range(of: "Quoted gift note"))
        text.addAttribute(TextInputAttributes.customEmoji,
                          value: TextInputTextCustomEmojiAttribute(fileId: 3, file: nil, emoji: "🎁"),
                          range: string.range(of: "🎁"))
        text.addAttribute(TextInputAttributes.textMention,
                          value: ChatTextInputTextMentionAttribute(peerId: recipient),
                          range: string.range(of: "Dana"))
        let url = TextInputTextUrlAttribute(url: "https://example.com/gift")
        text.addAttributes([.link: url, TextInputAttributes.textUrl: url], range: string.range(of: "gift page"))
        text.addAttributes([
            .font: NSFont.code(13),
            TextInputAttributes.code: "swift",
            TextInputAttributes.monospace: true,
            TextInputAttributes.quote: TextViewBlockQuoteData(id: 2, colors: .init(main: .systemBlue), isCode: true)
        ], range: string.range(of: "let gift = 1"))

        let model = StarGiftOriginalDetailsFooter.Model(text: text)
        XCTAssertTrue(model.isSupported)
        for width: CGFloat in [260, 340, 431] {
            XCTAssertGreaterThan(model.height(width: width), 24)
            guard case let .record(fields) = model.layout(width: width) else {
                XCTFail("layout must be a record")
                continue
            }
            XCTAssertEqual(fields["accessibility"]?.asString, text.string)
            XCTAssertEqual(fields["cardHeight"]?.asDouble.map { CGFloat($0) }, model.height(width: width))
        }
    }

    func testOriginalDetailsFooterDeclinesUnsupportedHostText() {
        let text = NSAttributedString(string: "Original gift details", attributes: [
            .font: NSFont.systemFont(ofSize: 13),
            NSAttributedString.Key("test.unsupported-attribute"): NSObject()
        ])
        XCTAssertFalse(StarGiftOriginalDetailsFooter.Model(text: text).isSupported)
    }
}
