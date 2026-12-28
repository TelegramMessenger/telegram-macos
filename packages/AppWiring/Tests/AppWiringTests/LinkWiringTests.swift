import ChatCore; import AppWiring
import ChatInputText
import Foundation
@testable import InputDataUI
import InputTextView
@testable import InstantPageUI
import LoomCore
import LoomUI
import PlatformServices
import Postbox
import SwiftSignalKit
import TelegramCore
import TelegramLinks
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
        for (entity, words) in [(MessageTextEntityType.PhoneNumber, "PhoneNumber"), (.BankCard, "CardNumber"), (.TonAddress, "Address"), (.TextMention(peerId: context.peerId), "Name")] {
            XCTAssertEqual(links.localizeLinkCopy(links.makeLinkType((ChatMessageEntities.linkValue(entity, text: String(repeating: "4", count: 48), message: nil, context: context, openInfo: { _, _, _, _ in }, botCommand: { _ in }, hashtag: { _ in }, applyProxy: { _ in }, openBank: { _ in }, openPhoneNumber: nil, openTonAddress: { _ in }, confirm: false)!, "text"))), localizedString("Text.Context.Copy." + words))
        }
    }

    func testAProxyLinkWithoutAServerLeavesTheProxyOnBeforeSignIn() throws {
        let manager = try account().sharedContext.accountManager, server = ProxyServerSettings(host: "proxy.example", port: 1080, connection: .socks5(username: nil, password: nil))
        var kept: [ProxySettings] = []
        func change(_ update: @escaping (ProxySettings) -> ProxySettings) {
            let count = kept.count
            _ = (updateProxySettingsInteractively(accountManager: manager) { settings in
                let changed = update(settings)
                DispatchQueue.main.async { kept.append(changed) }
                return changed
            }).start()
            waitUntil("The settings are saved") { kept.count > count }
        }
        change { _ in ProxySettings(enabled: true, servers: [server], activeServer: server, useForCalls: false) }
        let links = ["tg://socks", "tg://socks?server=proxy.example&port=none", "tg://proxy?server=proxy.example&port=443", "tg://socks?server=proxy.example&port=99999"]
        for link in links {
            XCTAssertTrue(AppLinks.openSignedOut(link, accountManager: manager))
            change { $0 }
            XCTAssertEqual(kept.last?.activeServer, server, link)
        }
        XCTAssertEqual(notices, links.count)
    }

    func testAPageAsksBeforeALinkOpensAnotherSiteThanItNames() throws {
        let links = [("Read more", "https://other.example/a"), ("example.org", "https://example.org/a"), ("example.org", "https://other.example/b")]
        let page = InstantPage(blocks: links.map { .paragraph(.url(text: .plain($0.0), url: $0.1, webpageId: nil)) }, media: [:], isComplete: true, rtl: false, url: "", views: nil)
        let content = TelegramMediaWebpageLoadedContent(url: "", displayUrl: "", hash: 0, type: nil, websiteName: nil, title: nil, text: nil, embedUrl: nil, embedType: nil, embedSize: nil, duration: nil, author: nil, isMediaLargeByDefault: nil, imageIsVideoCover: false, image: nil, file: nil, story: nil, attributes: [], instantPage: page)
        let article = InstantPageArticle(context: try account(), url: "", webPage: TelegramMediaWebpage(webpageId: MediaId(namespace: 0, id: 1), content: .Loaded(content)))
        let stop = article.session.subscribeDocument { _ in }
        defer { stop() }
        let asked = links.map { link in
            article.publish(["openUrl", .string(link.1), "", ""])
            settle()
            return notices
        }
        XCTAssertEqual(asked, [0, 0, 1])
    }

    func testALinkToASettingSaysWhatTheServerRefuses() throws {
        let server = PendingPageServer("resetAuthorizations", "getPassword", "getPrivacy", "getSupport"), context = try account(server: server)
        let question = "RecentSessions.Confirm.TerminateOthers", unknown = "UnknownError"
        var said: [Value?] = []
        LoomAsk.presentProvider = { _, spec, _, _, _, _, _, reply in
            if case let .record(spec) = spec { said.append(spec["text"]) }
            reply(LoomAsk.answer(button: "ok", checked: false))
        }
        watch("passkeys.setup_email", asModal: true)
        let refusals: [(InAppSettingsSection, Int32, [String])] = [(.devices(.terminate_sessions), 406, [question, "RecentSessions.Error.FreshReset"]), (.devices(.terminate_sessions), 400, [question, unknown]),
                                                                   (.privacy(.email), 400, [unknown]), (.privacy(.last_seen), 400, [unknown]), (.privacy(.auto_delete(nil)), 400, [unknown]), (.ask_question, 400, [unknown])]
        for (section, code, words) in refusals {
            said = []
            execute(inapp: .route(.settings(link: "", section: section), context))
            waitUntil("The server is asked") { server.requestCount > 0 }
            server.refuse("REFUSED", code: code)
            waitUntil("The person hears it: \(section)") { said == words.map { .string(localizedString($0)) } }
        }
        XCTAssertTrue(OpenedScreen.opened.isEmpty)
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
