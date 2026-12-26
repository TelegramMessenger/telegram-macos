import ChatCore; import AppWiring
import ChatInputText
import ChatListUI
import Foundation
@testable import InputDataUI
import InputTextView
import LoomUI
import PlatformServices
import Postbox
import SettingsUI
import SwiftSignalKit
import XCTest

final class LinkWiringTests: WiringTestCase {
    override func setUp() {
        super.setUp()
        installLinks(AppLinks(window: { [window] in window }))
        InputDataUIHooks.install(mainWindow: { [window] in window }, loomEnvironment: { [environment] _ in environment }, globalLinkExecutor: { globalLinkExecutor })
    }

    func testEveryKindOfLinkHasItsMenuWords() throws {
        let context = try account(), links = globalLinkExecutor
        let cases: [(inAppLink, LinkType, String)] = [
            (.external(link: "https://example.org", false), .plain, "Link"), (.external(link: "a@example.org", false), .email, "Email"),
            (.route(.joinchat(link: "", ""), context), .inviteLink, "InviteLink"),
            (.route(.stickerPack(link: "", .emoji("a"), peerId: nil), context), .emojiPack, "EmojiPack"),
            (.route(.stickerPack(link: "", .stickers("a"), peerId: nil), context), .stickerPack, "StickerPack"),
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

    func testPluginActivationInstallsSharedHooksAndLinks() throws {
        let context = try account()
        let previousSettings = SettingsPluginHooks.open, previousHeader = ChatListPluginHooks.headerMenu, previousSide = ChatPluginHooks.toggleSidePanel
        defer {
            TelegramLoomPlugins.shutdown()
            SettingsPluginHooks.open = previousSettings
            ChatListPluginHooks.headerMenu = previousHeader
            ChatPluginHooks.toggleSidePanel = previousSide
        }
        SettingsPluginHooks.open = nil
        ChatListPluginHooks.headerMenu = nil
        ChatPluginHooks.toggleSidePanel = nil
        TelegramLoomPlugins.activate(context, passcode: .single(false), host: TelegramLoomPluginHost(publisherKey: nil, repositoryURL: nil))
        XCTAssertTrue(TelegramLoomPlugins.isActive(context))
        XCTAssertNotNil(SettingsPluginHooks.open)
        XCTAssertNotNil(ChatListPluginHooks.headerMenu)
        XCTAssertNotNil(ChatPluginHooks.toggleSidePanel)
        XCTAssertFalse(TelegramLoomPlugins.link("tg://plugins", context: context))
        XCTAssertFalse(TelegramLoomPlugins.link("tg://plugin?id=demo", context: context))
        XCTAssertNil(TelegramLoomPlugins.pluginChatKind(nil))
        var completed: [Bool] = []
        execute(inapp: inApp(for: "tg://plugins" as NSString, context: context), afterComplete: { completed.append($0) })
        XCTAssertEqual(completed, [false])
        TelegramLoomPlugins.shutdown()
        XCTAssertFalse(TelegramLoomPlugins.isActive(context))
    }
}
