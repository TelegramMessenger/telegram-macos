import AppWiring
import ChatInputText
import Foundation
@testable import InputDataUI
import InputTextView
import LoomUI
import PlatformServices
import Postbox
import XCTest

final class LinkWiringTests: WiringTestCase {
    override func setUp() {
        super.setUp()
        installLinks(AppLinks(window: { [window] in window }))
        InputDataUIHooks.install(InputDataUIHooks(mainWindow: { [window] in window }, loomEnvironment: { [environment] _ in environment }, globalLinkExecutor: { globalLinkExecutor }))
    }

    func testEveryKindOfLinkHasItsMenuWords() throws {
        let context = try account(), links = globalLinkExecutor
        let cases: [(inAppLink, LinkType, String)] = [
            (.external(link: "https://example.org", false), .plain, "Link"), (.external(link: "a@example.org", false), .email, "Email"),
            (.joinchat(link: "", "", context: context, callback: { _, _, _, _ in }), .inviteLink, "InviteLink"),
            (.stickerPack(link: "", .emoji(.name("a")), context: context, peerId: nil), .emojiPack, "EmojiPack"),
            (.stickerPack(link: "", .stickers(.name("a")), context: context, peerId: nil), .stickerPack, "StickerPack"),
            (.botCommand("", { _ in }), .command, "Command"), (.hashtag("", { _ in }), .hashtag, "Hashtag"), (.code("", { _ in }), .code, "Code"),
        ]
        for (link, type, words) in cases {
            XCTAssertEqual(links.makeLinkType((link, "text")), type)
            XCTAssertEqual(links.localizeLinkCopy(type), localizedString("Text.Context.Copy." + words))
        }
    }

    func testTextOfAPageKeepsItsFormatWhenCopied() throws {
        var page = LoomUIContext(theme: LoomTheme(colors: [:], isDark: false), localize: { $0 })
        page.connectLinks()
        XCTAssertNotNil(page.textMenu)
        let text = NSMutableAttributedString(string: "bold link")
        text.addAttribute(TextInputAttributes.bold, value: true as NSNumber, range: NSRange(location: 0, length: 4))
        text.addAttribute(.link, value: "https://example.org", range: NSRange(location: 5, length: 4))
        XCTAssertEqual(page.copyAttributedText?(text), true)
        XCTAssertEqual(pasteboard.string(forType: .string), "bold link")
        let data = try XCTUnwrap(pasteboard.data(forType: PlatformPasteboardType("TelegramTextPboardType")))
        XCTAssertEqual(Set(try AdaptedPostboxDecoder().decode(ChatTextInputState.self, from: data).attributes.map { "\($0)" }),
                       Set([ChatTextInputAttribute.bold(0 ..< 4), .url(5 ..< 9, "https://example.org")].map { "\($0)" }))
    }
}
