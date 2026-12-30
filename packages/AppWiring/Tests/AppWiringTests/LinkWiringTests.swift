import AppAnalytics
import ChatCore; import AppWiring
import ChatInputText
import ChatListUI
import ChatModeTypes
import Foundation
@testable import InputDataUI
import Localization
@testable import InstantPageUI
import LoomCore
import LoomUI
import PeerInfoUI
import PlatformServices
import LoomTelegram
import SwiftSignalKit
import TelegramContext
@_spi(Testing) import TelegramCore
import TelegramLinks
import TelegramUtils
import XCTest

private let room: (EnginePeer.Id, String, TelegramChannelInfo, TelegramChannelFlags) -> EngineRawPeer = { TelegramChannel(id: $0, accessHash: .genericPublic(1), title: $1, username: $1, photo: [], creationDate: 0, version: 0, participationStatus: .member, info: $2, flags: $3, restrictionInfo: nil, adminRights: nil, bannedRights: nil, defaultBannedRights: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, emojiStatus: nil, approximateBoostLevel: nil, subscriptionUntilDate: nil, verificationIconFileId: nil, sendPaidMessageStars: nil, linkedMonoforumId: nil) }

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
        let server = PendingPageServer("getWebPagePreview")
        let article = InstantPageArticle(context: try account(server: server), url: "", webPage: TelegramMediaWebpage(webpageId: EngineMedia.Id(namespace: 0, id: 1), content: .Loaded(content)))
        let stop = article.session.subscribeDocument { _ in }
        defer { stop() }
        let asked = links.map { link in
            article.publish(["openUrl", .string(link.1), "", ""])
            settle()
            return notices
        }
        XCTAssertEqual(asked, [0, 0, 1])
        article.publish(["openUrl", .string(links[2].1), "0:1", ""])
        refuse(server, "WEBPAGE_NOT_FOUND", after: "The page of the link is asked for") { $0 > 0 }
        waitUntil("Without its page the link opens the site") { notices == 2 }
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
            refuse(server, "REFUSED", code: code, after: "The server is asked") { $0 > 0 }
            waitUntil("The person hears it: \(section)") { said == words.map { .string(_NSLocalizedString($0)) } }
        }
        XCTAssertTrue(OpenedScreen.opened.isEmpty)
    }

    func testALinkToABotNobodyHasSaysSo() throws {
        let server = PendingPageServer("resolveUsername"), context = try account(server: server)
        for (index, action) in ["startgroup", "startchannel"].enumerated() {
            AppLinks.open("https://t.me/nobodybot?" + action, startsInteractively: true, in: context)
            refuse(server, "USERNAME_NOT_OCCUPIED", after: "The bot is looked for") { $0 > 0 }
            waitUntil("The person hears it: \(action)") { notices == index + 1 }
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
        XCTAssertEqual(Set(try EngineAdaptedPostboxDecoder().decode(ChatTextInputState.self, from: data).attributes.map { "\($0)" }),
                       Set([ChatTextInputAttribute.bold(0 ..< 4), .url(5 ..< 9, "https://example.org")].map { "\($0)" }))
    }

    func testExternalLinksOpenTheExpectedScreen() throws {
        enum Opened: Equatable { case profile(EnginePeer.Id, PeerMediaCollectionMode? = nil, Int32? = nil), chat(EnginePeer.Id?, Int32? = nil, ChatInitialAction? = nil), screen(String), boost }
        PeerInfoUIHooks.install()
        let server = PendingPageServer("getBoostsStatus"), context = try account(server: server), win = window
        let id: (EnginePeer.Id.Namespace, Int64) -> EnginePeer.Id = { EnginePeer.Id(namespace: $0, id: ._internalFromInt64Value($1)) }
        let (alice, bot, news, club, forum) = (id(Namespaces.Peer.CloudUser, 11), id(Namespaces.Peer.CloudUser, 12), id(Namespaces.Peer.CloudChannel, 13), id(Namespaces.Peer.CloudChannel, 14), id(Namespaces.Peer.CloudChannel, 15))
        let peers: [(String, EngineRawPeer)] = [("alice", wiringUser(alice, "alice")), ("helper", TelegramUser(id: bot, accessHash: .personal(1), firstName: "helper", lastName: nil, username: "helper", phone: nil, photo: [], botInfo: BotUserInfo(flags: [], inlinePlaceholder: nil), restrictionInfo: nil, flags: [], emojiStatus: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil)), ("news", room(news, "news", .broadcast(.init(flags: [])), [])), ("club", room(club, "club", .group(.init(flags: [])), [])), ("forum", room(forum, "forum", .group(.init(flags: [])), [.isForum]))]
        context.bindings = AccountContextBindings(rootNavigation: { [navigation] in navigation }, mainController: { [navigation] in navigation })
        watch("chat.screen", "chatlist.pane")
        watch("app.peer_picker", asModal: true)
        LoomScreenIndex.added["peerinfo.root"] = LoomScreenEntry(source: .source("Rect()"), header: LoomScreenHeader(id: "peerinfo.root"))
        addTeardownBlock { LoomScreenIndex.added["peerinfo.root"] = nil }
        var stored = false
        _ = (context.engine.messages.debugApplySampleUpdates { tx in
            tx.updatePeersInternal(peers.map(\.1)) { $1 }
            for (name, peer) in peers { if let entry = EngineCodableEntry(CachedResolvedByNamePeer(peerId: peer.id, timestamp: Int32(Date().timeIntervalSince1970))) { tx.putItemCacheEntry(id: EngineItemCacheEntryId(collectionId: Namespaces.CachedItemCollection.resolvedByNamePeers, key: CachedResolvedByNamePeer.key(name: name)), entry: entry) } }
        } |> deliverOnMainQueue).start(completed: { stored = true })
        waitUntil("Peers are stored") { stored }
        let rows: [(String, Opened, () -> Void)] = (peers.map { ("https://t.me/\($0.0)?profile", Opened.profile($0.1.id)) } + [
            ("tg://resolve?domain=alice&profile", .profile(alice)), ("https://t.me/alice/a/1", .profile(alice, .stories, 1)), ("https://t.me/forum/a/1", .profile(forum, .stories, 1)),
            ("https://t.me/alice/c/1", .profile(alice, .gifts, 1)), ("https://t.me/forum/c/1", .profile(forum, .gifts, 1)),
            ("https://t.me/alice", .chat(alice)), ("https://t.me/news/5", .chat(news, 5)), ("https://t.me/helper?start=hi", .chat(bot, nil, .start(parameter: "hi", behavior: .interactive))),
            ("https://t.me/club?voicechat", .chat(club, nil, .joinVoiceChat(nil))), ("https://t.me/helper?startgroup", .screen("app.peer_picker")),
            ("https://t.me/forum", .screen("chatlist.pane")), ("https://t.me/news?boost", .boost),
        ]).map { link, expected in (link, expected, { AppLinks.open(link, startsInteractively: true, in: context) }) } + [
            ("openLink", .profile(alice, .stories, 2), { context.openLink("https://t.me/alice/a/2") }),
            ("browser", .profile(news, .stories, 3), { AppActions.perform(.browserOpenLink, context, ("https://t.me/news/a/3", win, false, {})) }),
            ("about", .profile(alice, .gifts, 4), { _ = AppActions.perform(.aboutFeatureOpenLink, context, ("https://t.me/alice/c/4", Analytics.shared.unresolvedContext())) }),
            ("instantPage", .profile(news, .gifts, 5), { AppActions.perform(.instantPageOpenUrl, context, ("https://t.me/news/c/5", nil, false, win, { _ in }, { _ in })) }),
        ]
        for (name, expected, open) in rows {
            navigation.to(index: 0)
            OpenedScreen.opened = []
            let boosts = server.requestCount
            open()
            waitUntil(name, timeout: 1.5) { PeerInfoSession<WiredAccount>.binding(self.navigation.controller) != nil || !OpenedScreen.opened.isEmpty || server.requestCount > boosts }
            let actual: Opened? = if let s = PeerInfoSession<WiredAccount>.binding(navigation.controller), OpenedScreen.opened.isEmpty {
                .profile(s.peerId, Mirror(reflecting: s).children.first { $0.label == "mediaMode" }?.value as? PeerMediaCollectionMode, Mirror(reflecting: s).children.first { $0.label == "albumId" }?.value as? Int32)
            } else if let first = OpenedScreen.opened.first {
                first.id == "chat.screen" ? .chat(first.peer(), (first.native["focus"] as? ChatFocusTarget)?.messageId.id, first.native["action"] as? ChatInitialAction) : .screen(first.id)
            } else if server.requestCount > boosts { .boost } else { nil }
            XCTAssertEqual(actual, expected, name)
            if name == "https://t.me/alice?profile" {
                let depth = navigation.stack.count
                open()
                settle()
                XCTAssertEqual(navigation.stack.count, depth, name)
            }
        }
    }

    func testALinkIntoAForumThatIsClosedToThePersonSaysSo() throws {
        let server = PendingPageServer("getMessages"), context = try account(server: server), forum = EnginePeer.Id(namespace: Namespaces.Peer.CloudChannel, id: ._internalFromInt64Value(15))
        var stored = false
        _ = (context.engine.messages.debugApplySampleUpdates { $0.updatePeersInternal([room(forum, "forum", .group(.init(flags: [])), [.isForum])]) { $1 } } |> deliverOnMainQueue).start(completed: { stored = true })
        waitUntil("The forum is stored") { stored }
        AppLinks.open("https://t.me/c/15/7", startsInteractively: true, in: context)
        refuse(server, "CHANNEL_PRIVATE", after: "The message is asked for") { $0 > 0 }
        waitUntil("The person hears it") { toasts == [_NSLocalizedString("Alert.PrivateChannel.AccessError")] }
    }

    func testPluginActivationInstallsSharedHooksAndLinks() throws {
        let context = try account()
        let previousHeader = ChatListPluginHooks.headerMenu, previousSide = ChatPluginHooks.toggleSidePanel
        defer {
            TelegramLoomPlugins.shutdown()
            ChatListPluginHooks.headerMenu = previousHeader
            ChatPluginHooks.toggleSidePanel = previousSide
        }
        XCTAssertTrue(LoomTelegramLibraries.registry().unimplemented.contains("navigate.plugins"))
        ChatListPluginHooks.headerMenu = nil
        ChatPluginHooks.toggleSidePanel = nil
        TelegramLoomPlugins.activate(context, passcode: .single(false), host: TelegramLoomPluginHost(publisherKey: nil, repositoryURL: nil))
        XCTAssertTrue(TelegramLoomPlugins.isActive(context))
        XCTAssertFalse(libraries.unimplemented.contains("navigate.plugins"))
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
