import AppKit
import BuildConfig
import ChatCore
import ChatHeaderPanels
import ChatHistoryModel
@testable import ChatInputPanel
import ChatModeTypes
import ColorPalette
import ChatMessageContent
import TelegramMedia
import HostedRows
import InAppSettings
@testable import InlineStickerLayer
@testable import InlineStickers
import InputDataUI
import InstantPageRendering
import Localization
import LoomCore; import LoomUI
import OpenSSLEncryption
import Postbox; import SwiftSignalKit
import TelegramContext; import TelegramCore; import TelegramTheme; import TelegramUtils
import LoomAppKit; import FoundationUtils; import Colors
import InputView
import XCTest
@testable import ChatUI

final class ChatHistoryMediaModeTests: XCTestCase {
    struct MentionLink { let username: String }

    static let initializeAccountEnvironment: Void = {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).path
        let logger = Logger(rootPath: root, basePath: root + "/logs")
        logger.logToFile = false; logger.logToConsole = false
        Logger.setSharedLogger(logger)
        initializeAccountManagement()
    }()

    override func setUp() {
        super.setUp()
        UITestBootstrap.install()
        ChatMediaUIHooks.install(.placeholder)
        if !ChatInputUIHooks.isInstalled { ChatInputUIHooks.install(.placeholder) }
        LinkHooks.install(.init(callbackLink: { text, _ in text }, openExternalLink: { _, _ in }, markdownLink: { $0 }, externalLink: { _, text in text }))
        installChatHistoryTestHooks(mentionLink: { MentionLink(username: $0) }, inAppLink: { PreviewInAppLink() })
    }

    func testVideoTimecodeKeepsOneSpoilerAndLinksToThePrivateChannel() throws {
        let context = try sharedCardAccount()
        let peerId = PeerId(namespace: Namespaces.Peer.CloudChannel, id: ._internalFromInt64Value(123))
        let channel = makeChatTestChannel(id: peerId, title: "News", info: .broadcast(.init(flags: [])))
        let message = makeChatTestMessage(stableId: 1, id: MessageId(peerId: peerId, namespace: Namespaces.Message.Cloud, id: 42), timestamp: 0, author: channel, text: "intro 1:30")
        let spans = try XCTUnwrap(ChatMessageEntities.bodySpans(message.text, entities: [.init(range: 0 ..< 5, type: .Spoiler)], message: message, context: context, fontSize: 13,
            openInfo: { _, _, _, _ in }, botCommand: { _ in }, hashtag: { _ in }, applyProxy: { _ in }, textColor: .black, linkColor: .black, monospacedCode: .black,
            openPhoneNumber: nil, openTonAddress: nil, ignoreLinks: false, spoilers: true, mediaDuration: 120))
        XCTAssertEqual(spans.spoilerRanges, [NSRange(location: 0, length: 5)])
        XCTAssertEqual(spans.links.map { $0.value as? String }, ["t.me/c/123/42?t=90"])
    }

    func testArticleSlideshowMountsAndReusesTheMediaViewDirectly() throws {
        let context = try sharedCardAccount()
        let parent = makeChatTestMessage(stableId: 1, id: MessageId(peerId: context.peerId, namespace: Namespaces.Message.Cloud, id: 1), timestamp: 0)
        let webpage = TelegramMediaWebpage(webpageId: MediaId(namespace: 0, id: 0), content: .Pending(0, nil))
        let articleMedia = InstantPageMedia(index: 7, media: webpage, webpage: webpage, url: nil, caption: nil, credit: nil)
        let size = NSSize(width: 320, height: 180)
        let pager = try XCTUnwrap(ArticleSlides.make(frame: CGRect(origin: .zero, size: size)))
        let slider = try XCTUnwrap(ArticleSlides.of(pager))
        let hooks = ChatMessageContentHooks.shared
        var created: [ChatLoomMediaView] = []
        let mediaHooks = ChatMessageContentHooks(makeMediaView: { frame in
            guard let media = ChatLoomMediaView(frame: frame) else { return nil }
            created.append(media); return media
        })
        ChatMessageContentHooks.shared = mediaHooks
        defer { slider.clean(); ChatMessageContentHooks.shared = hooks }

        func configure() {
            slider.configure(medias: [articleMedia], context: context, config: { media, _, _, _ in (parent, ChatMediaLayoutParameters(presentation: .Empty, media: media, automaticDownload: false)) }, size: size)
        }
        func mountedMedia() -> NSView? {
            var mounted: NSView?
            pager.runtime.root.forEachDescendant { if $0.style.image == "articleSlide:7" { mounted = pager.nativeView(for: $0) } }
            return mounted
        }
        configure()
        let media = try XCTUnwrap(created.first)
        XCTAssertTrue(mountedMedia() === media.view && media.view.frame.size == size && pager.currentMediaIndex == 7)
        configure()
        XCTAssertTrue(created.count == 1 && mountedMedia() === media.view)
        slider.clean()
        XCTAssertTrue(mountedMedia() == nil && media.view.superview == nil && media.media == nil && pager.currentMediaIndex == nil)
        ChatMessageContentHooks.shared = .init()
        configure()
        XCTAssertTrue(mountedMedia() == nil && pager.currentMediaIndex == 7)
        ChatMessageContentHooks.shared = mediaHooks
        configure()
        XCTAssertTrue(created.count == 2 && mountedMedia() === created.last?.view && pager.currentMediaIndex == 7)
    }

    func testInputContextEntriesOrderingAndCommonRowFields() throws {
        let context = try sharedCardAccount()
        let interaction = ChatInteraction(chatLocation: .peer(context.peerId), context: context, mode: .history)
        let helper = InputContextHelper(chatInteraction: interaction)
        let first = user(context.peerId, name: "First"), second = user(.init(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(2)), name: "Second")
        let command = ChatInputCommand(peer: EnginePeer(first), command: .init(text: "start", description: "Start"))
        let cases: [(ChatPresentationInputQueryResult?, [InputContextEntry])] = [
            (nil, []), (.mentions([second, first, second]), [.peer(second), .peer(first)]),
            (.contextRequestResult(first, nil), []), (.commands([command, command]), [.command(command), .command(command)]),
            (.hashtags("news", ["news", "updates"], nil), [.hashtag("news"), .hashtag("updates")]),
            (.shortcut([], ""), []), (.stickers([]), []), (.emoji([], [], true), []),
            (.emoji(["🙂"], [], true), [.emoji(["🙂"], [], true)]),
            (.searchMessages(([], nil, { _ in }), [second, first], "query"), [.peer(second), .peer(first)])
        ]
        for (query, expected) in cases {
            let received = expectation(description: "rows")
            let d = (helper.entries(for: query, initialSize: .init(width: 400, height: 100), chatInteraction: interaction) |> deliverOnMainQueue).start(next: {
                XCTAssertEqual($0, expected); received.fulfill()
            })
            wait(for: [received], timeout: 3); d.dispose()
        }

        let entries: [InputContextEntry] = [.hashtag("news"), .inlineRestricted("Restricted"), .webView(botId: context.peerId, text: "Open", url: "https://example.org"), .contextMediaResult(1, nil, .init(entries: [], results: [], sizes: [])), .sticker(.init(entries: [], results: [], sizes: [], maxCount: 3))]
        let rows = InputContextLoomRecordCache().rows(entries, kind: "inline", context: context, appearance: Appearance(language: appCurrentLanguage, presentation: theme), width: 400)
        let records = try XCTUnwrap(rows.value.asList).compactMap { if case let .record(r) = $0 { return r }; return nil }
        XCTAssertEqual(records.map { $0["kind"] }, [.string("hashtag"), .string("restricted"), .string("webView"), .string("mediaRow")])
        XCTAssertEqual(records.dropFirst().map { $0["title"] }, [.string("Restricted"), .string("Open"), .string("")])
        for r in records { XCTAssertTrue(r["detail"] == .string("") && r["height"] == nil && r["label"] == nil && r["accessibilityValue"] == nil) }
        XCTAssertTrue(records.first?["hashtag"] == .string("news") && rows.peers.isEmpty && rows.emojis.isEmpty)
    }

    func testGroupPreviewInvisibleRankPinnedAndPaidMessages() throws {
        applyMacEnglishStrings()
        let context = try sharedCardAccount()
        let peerId = PeerId(namespace: Namespaces.Peer.CloudGroup, id: ._internalFromInt64Value(2))
        let groupPeer = makeChatTestGroup(id: peerId, title: "Group", participantCount: 3)
        let author = user(PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(3)), name: "Sender")
        let baseMsg = makeChatTestMessage(stableId: 1, id: MessageId(peerId: peerId, namespace: Namespaces.Message.Cloud, id: 1), timestamp: 1_800_000_000, flags: [.Incoming], author: author, text: "Hello, group", attributes: [EditedMessageAttribute(date: 1_800_000_010, isHidden: false)], peers: SimpleDictionary([peerId: groupPeer, author.id: author]))
        let history = ChatInteraction(chatLocation: .peer(peerId), context: context, mode: .history)
        let preview = ChatInteraction(chatLocation: .peer(peerId), context: context, mode: .preview)
        XCTAssertTrue(preview.disableSelectAbility)
        for render: ChatItemRenderType in [.bubble, .list] {
            let entry = ChatHistoryEntry.MessageEntry(baseMsg, baseMsg.index, true, render, .Full(rank: "Admin", rankType: .admin, header: .normal), nil, .init())
            let normalRow = try XCTUnwrap(prepareRows([entry], interaction: history).first as? ChatCompactTextItem)
            let previewRow = try XCTUnwrap(prepareRows([entry], interaction: preview).first as? ChatCompactTextItem)
            let nh = try XCTUnwrap(render == .list ? normalRow.listHeader : normalRow.chrome.header), ph = try XCTUnwrap(render == .list ? previewRow.listHeader : previewRow.chrome.header)
            XCTAssertEqual(ph.author.attributedString, nh.author.attributedString); XCTAssertEqual(ph.badge?.attributedString, nh.badge?.attributedString)
            XCTAssertTrue(ph.badge != nil && previewRow.edit?.label != nil && previewRow.dateText?.string == normalRow.dateText?.string && previewRow.peer?.id == author.id && previewRow.geometry?.contentFrame == normalRow.geometry?.contentFrame)
            if render == .bubble {
                XCTAssertTrue(previewRow.canHasFloatingPhoto && previewRow.chrome.avatarInset > 0 && previewRow.chrome.avatarInset == normalRow.chrome.avatarInset && previewRow.leftInset == normalRow.leftInset)
            } else {
                XCTAssertEqual(try XCTUnwrap(previewRow.textRowLayout(width: previewRow.width, textOffset: 0)).chrome?.avatars.map(\.peer.id), [author.id])
            }
            for (rank, rankType, visible) in [("\u{3164}", AdminBadgeType.admin, false), ("\u{3164}", AdminBadgeType.none, false), ("Admin", AdminBadgeType.admin, true)] {
                let row = try XCTUnwrap(prepareRows([.MessageEntry(baseMsg, baseMsg.index, false, render, .Full(rank: rank, rankType: rankType, header: .normal), nil, .init())], interaction: history, width: 460).first as? ChatCompactTextItem)
                let header = try XCTUnwrap(render == .list ? row.listHeader : row.chrome.header)
                XCTAssertEqual(header.badge != nil, visible); XCTAssertEqual(header.badgeBox != nil, visible)
                XCTAssertEqual(try XCTUnwrap(row.textRowLayout(width: 460, textOffset: 0)).body.layout.attributedString.string, baseMsg.text)
            }
            let unnamed = user(PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(4)), name: "\u{3164}")
            let unnamedMsg = makeChatTestMessage(stableId: 2, id: MessageId(peerId: peerId, namespace: Namespaces.Message.Cloud, id: 2), timestamp: 1_800_000_000, flags: [.Incoming], author: unnamed, text: "From a blank name", peers: SimpleDictionary([peerId: groupPeer, unnamed.id: unnamed]))
            let unnamedRow = try XCTUnwrap(prepareRows([.MessageEntry(unnamedMsg, unnamedMsg.index, false, render, .Full(rank: nil, rankType: .none, header: .normal), nil, .init())], interaction: history, width: 460).first as? ChatCompactTextItem)
            XCTAssertEqual(try XCTUnwrap(unnamedRow.textRowLayout(width: 460, textOffset: 0)).body.layout.attributedString.string, unnamedMsg.text)
        }

        let pinnedPeerId = PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(5))
        let pinnedPeer = user(pinnedPeerId, name: "Peer")
        let pinnedMsg = makeChatTestMessage(stableId: 1, id: MessageId(peerId: pinnedPeerId, namespace: Namespaces.Message.Cloud, id: 1), timestamp: 1_800_000_000, tags: [.pinned], author: pinnedPeer, text: "asdf", peers: SimpleDictionary([pinnedPeerId: pinnedPeer]))
        let pinned = ChatInteraction(chatLocation: .peer(pinnedPeerId), context: context, mode: .pinned)
        XCTAssertTrue(ChatCompactChrome.supportsHistory(pinnedMsg, interaction: pinned) && ChatCompactChrome.historyMode(pinned))
        XCTAssertNotNil((prepareRows([.MessageEntry(pinnedMsg, pinnedMsg.index, true, .bubble, .Full(rank: nil, rankType: .none, header: .normal), nil, .init())], interaction: pinned).first as? ChatCompactTextItem)?.dateText)

        let mikhail = user(PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(2)), name: "Mikhail"), me = user(context.peerId, name: "Me")
        let stars = StarsAmount(value: 1000, nanos: 0)
        let paidGroup = makeChatTestChannel(id: PeerId(namespace: Namespaces.Peer.CloudChannel, id: ._internalFromInt64Value(3)), title: "Group", info: .group(.init(flags: [])), sendPaidMessageStars: stars)
        let intro = String(repeating: "Here is the message. ", count: 28) + "\n", body = intro + "Quoted text"
        let paidAttrs: [MessageAttribute] = [PaidStarsMessageAttribute(stars: stars, postponeSending: false), EditedMessageAttribute(date: 1_800_000_010, isHidden: false), TextEntitiesMessageAttribute(entities: [.init(range: intro.utf16.count..<body.utf16.count, type: .BlockQuote(isCollapsed: false))])]
        for (peer, sender, notice) in [(mikhail as Peer, mikhail, "Mikhail paid 1000 Stars to send a message" as String?), (mikhail, me, "You paid 1000 Stars to send a message"), (paidGroup, mikhail, nil), (paidGroup, me, nil)] {
            var paidPeers: [PeerId: Peer] = [peer.id: peer]; paidPeers[sender.id] = sender
            let msg = makeChatTestMessage(stableId: 1, id: MessageId(peerId: peer.id, namespace: Namespaces.Message.Cloud, id: 1), timestamp: 1_800_000_000, flags: sender.id == me.id ? [] : [.Incoming], author: sender, text: body, attributes: paidAttrs, peers: SimpleDictionary(paidPeers))
            let entries = messageEntries([MessageHistoryEntry(message: msg, isRead: true, location: nil, monthLocation: nil, attributes: .init(authorIsContact: false))], location: .peer(peer.id), renderType: .bubble, timeDifference: 2, chatTheme: theme, accountPeerId: context.peerId)
            XCTAssertEqual(entries.map(\.isFakeMessage), notice == nil ? [false] : [true, false])
            let interaction = ChatInteraction(chatLocation: .peer(peer.id), context: context, mode: .history)
            for rows in [prepareRows(entries, interaction: interaction), prepareRows(entries, interaction: interaction, visibleRows: NSRange(location: 0, length: entries.count))] {
                let messages = rows.compactMap { $0 as? ChatCompactTextItem }, services = rows.compactMap { $0 as? ChatLoomHistoryServiceItem }
                XCTAssertEqual(services.map { $0.serviceText.attributedString.string }, notice.map { [$0] } ?? [])
                if let service = services.first { XCTAssertEqual(ChatLoomDrawnService.service(service, width: service.width)?.kind, .service) }
                let row = try XCTUnwrap(messages.first)
                let dateStr = try XCTUnwrap(row.date).attributedString.string
                XCTAssertTrue(row.message?.text == body && row.foldedBody != nil && !dateStr.isEmpty && row.edit?.label != nil)
                XCTAssertEqual(row.paid?.count.attributedString.string, notice == nil ? "1000" : nil)
            }
        }
    }

    func testGramTransferReactionsAndContextMenuEdge() throws {
        final class MountedCard: LoomNativeControl { let view = NSView(); func update(_ element: Element, theme: LoomTheme, animated: Bool) {} }
        let context = try sharedCardAccount()
        context.reactions.installAvailable(AvailableReactions(hash: 0, reactions: []))
        let peer = user(PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(2)), name: "Recipient"), author = user(context.peerId, name: "Sender")
        let seeded = expectation(description: "seed")
        let seed = context.account.postbox.transaction { $0.updatePeersInternal([author, peer], update: { _, u in u }) }.start(completed: { seeded.fulfill() })
        wait(for: [seeded], timeout: 5); seed.dispose()

        let interaction = ChatInteraction(chatLocation: .peer(peer.id), context: context, mode: .history)
        let media = TelegramMediaAction(action: .gramTransfer(amount: 100_000_000, peerAddress: "UQBvW8Z5huBkMJYdnfAEM5JqTNkuWX3diqYENkWsIL0XggGG", transactionId: "test-transfer", comment: nil, commentEncrypted: false))
        let reaction = ReactionsMessageAttribute(canViewList: true, isTags: false, reactions: [.init(value: .custom(1), count: 1, chosenOrder: 0)], recentPeers: [], topPeers: [])
        let rateData = ChatHistoryEntryData(nil, .init(walletFiatRate: .init(unitsPerGram: 1, currencySymbol: "$")))
        for render: ChatItemRenderType in [.bubble, .list] {
            let entries = [false, true].enumerated().map { idx, has -> ChatHistoryEntry in
                let m = makeChatTestMessage(stableId: UInt32(idx + 1), id: MessageId(peerId: peer.id, namespace: Namespaces.Message.Cloud, id: Int32(idx + 1)), timestamp: 1_800_000_000, author: author, attributes: has ? [reaction] : [], media: [media], peers: SimpleDictionary([peer.id: peer, author.id: author]))
                return .MessageEntry(m, m.index, true, render, .Full(rank: nil, rankType: .none, header: .normal), nil, rateData)
            }
            let width: CGFloat = 1600
            let rows = prepareRows(entries, interaction: interaction, width: width).compactMap { $0 as? ChatLoomHistoryServiceItem }
            let plain = try XCTUnwrap(rows.first { $0.message?.id.id == 1 }), reacted = try XCTUnwrap(rows.first { $0.message?.id.id == 2 })
            XCTAssertNil(plain.reactionsLayout)
            let reactedHeight = try XCTUnwrap(reacted.reactionsLayout).size.height
            XCTAssertEqual(reacted.height, plain.height + reactedHeight)
            let drawn = try XCTUnwrap(ChatLoomDrawnService.service(reacted, width: width))
            XCTAssertEqual(try XCTUnwrap(drawn.regions.first { $0.region == .text }?.frame).midX, width / 2, accuracy: 0.5)
            let card = try XCTUnwrap(drawn.layers.compactMap { if case let .walletTransfer(f) = $0 { return f }; return nil }.first)
            XCTAssertEqual(card.midX, width / 2, accuracy: 0.5)
            let owner = ChatLoomDrawnRows(textOffset: 0); owner.rowItem = { _ in reacted }
            let token = NSObject(); owner.begin(token, key: 2, revision: 1, palette: LoomTheme.light.identity, candidate: .service(drawn)); defer { owner.end(token) }
            let row = try XCTUnwrap(owner.registration(for: 2))
            let rFrame = try XCTUnwrap(row.regions.first { $0.region == .reactions }?.frame)
            XCTAssertEqual(rFrame.midX, card.midX, accuracy: 0.5); XCTAssertGreaterThanOrEqual(rFrame.minY, card.maxY); XCTAssertEqual(rFrame.maxY, reacted.height)
            guard case let .record(pres) = row.value, case let .record(chip)? = pres["reactions"]?.asList?.first else { return XCTFail() }
            XCTAssertEqual(chip["id"], .string("custom.1"))
        }

        let menuRow = try XCTUnwrap(prepareRows([.MessageEntry(cardMessage(chat: peer, media: [media], peers: [author]), cardMessage(chat: peer, media: [media], peers: [author]).index, true, .list, .Full(rank: nil, rankType: .none, header: .normal), nil, rateData)], interaction: interaction).first as? ChatLoomHistoryServiceItem)
        let frame = CGRect(x: 0, y: 0, width: 460, height: 260)
        let window = NSWindow(contentRect: frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false; defer { window.close() }
        let content = try XCTUnwrap(window.contentView)
        let list = try XCTUnwrap(ChatLoomHistoryList(context: context, environment: LoomUIEnvironment { LoomUIContext(theme: .light, localize: { $0 }) }, frame: frame, bubbleShape: .direct))
        let root = try XCTUnwrap(list.loomView), mountedCard = MountedCard(), origMedia = root.media
        root.media = { el, ch in el.style.id == "walletTransfer" ? mountedCard : origMedia?(el, ch) }
        content.addSubview(list.view)
        list.set(newestFirst: [menuRow], animated: false, drawnWidth: .init(points: frame.width, epoch: 1, isSettled: true))
        let card = mountedCard.view; XCTAssertTrue(card.window === window)
        let prevPresenter = LoomAppMenuHooks.customPresenter; defer { LoomAppMenuHooks.customPresenter = prevPresenter }
        for x in [card.bounds.minX + 8, card.bounds.maxX - 8] {
            let loc = card.convert(CGPoint(x: x, y: card.bounds.midY), to: nil)
            let hit = try XCTUnwrap(content.hitTest(loc)); XCTAssertTrue(hit === card || hit.isDescendant(of: card))
            let event = try XCTUnwrap(NSEvent.mouseEvent(with: .rightMouseDown, location: loc, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
            let presented = expectation(description: "menu")
            LoomAppMenuHooks.customPresenter = { _, options in guard let click = options.event else { return false }; XCTAssertTrue(click === event && click.locationInWindow == loc); presented.fulfill(); return true }
            if !list.handleNative(event) { root.rightMouseDown(with: event) }
            wait(for: [presented], timeout: 5)
        }
    }

    func testWidgetCaptionsFloatingDropSendFlightVideoDelayEmojiAndInlineAvatar() throws {
        let context = try sharedCardAccount()
        let peer = user(PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(2)), name: "Peer"), me = user(context.peerId, name: "Me")
        let interaction = ChatInteraction(chatLocation: .peer(peer.id), context: context, mode: .history)

        let widget = TelegramMediaWidget(width: 300, height: 120, payload: Data([0x78, 0x9c, 0x03, 0x00, 0x00, 0x00, 0x00, 0x01]))
        for (idx, caption) in ["", "Caption below", "Caption above"].enumerated() {
            let m = makeChatTestMessage(stableId: UInt32(idx + 1), id: MessageId(peerId: peer.id, namespace: Namespaces.Message.Cloud, id: Int32(idx + 1)), timestamp: 1_800_000_000, flags: [.Incoming], author: peer, text: caption, attributes: idx == 2 ? [InvertMediaMessageAttribute()] : [], media: [widget], peers: SimpleDictionary([peer.id: peer]))
            let item = try XCTUnwrap(prepareRows([.MessageEntry(m, m.index, true, .bubble, .Full(rank: nil, rankType: .none, header: .normal), nil, .init())], interaction: interaction).first as? ChatCompactWidgetMediaItem)
            let drawn = try XCTUnwrap(ChatLoomVisualBubble.makeCompact(item, key: idx + 1, store: ChatLoomVisualStore(owner: nil), textOffset: 0))
            XCTAssertTrue(drawn.widget?.source == "chatwidget:\(idx + 1)" && drawn.widget?.frame == item.geometry.media && drawn.widget?.frame.size == CGSize(width: 300, height: 120) && drawn.cells.isEmpty && (drawn.pill != nil) == (idx != 1))
            if idx == 0 { XCTAssertNil(item.geometry.caption) } else if idx == 1 { XCTAssertGreaterThanOrEqual(try XCTUnwrap(item.geometry.caption).minY, item.geometry.media.maxY) } else { XCTAssertLessThanOrEqual(try XCTUnwrap(item.geometry.caption).maxY, item.geometry.media.minY) }
        }

        let quoteMsg = makeChatTestMessage(stableId: 1, id: MessageId(peerId: peer.id, namespace: Namespaces.Message.Cloud, id: 10), timestamp: 1_800_000_000, flags: [.Incoming], author: peer, text: "Message to quote", peers: SimpleDictionary([peer.id: peer]))
        let quoteItem = try XCTUnwrap(prepareRows([.MessageEntry(quoteMsg, quoteMsg.index, true, .bubble, .Full(rank: nil, rankType: .none, header: .normal), nil, .init())], interaction: interaction).first as? ChatCompactTextItem)
        let frame = CGRect(x: 0, y: 0, width: 460, height: 160)
        let window = NSWindow(contentRect: frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false; defer { window.close() }
        let content = try XCTUnwrap(window.contentView)
        let list = try XCTUnwrap(ChatLoomHistoryList(context: context, environment: LoomUIEnvironment { LoomUIContext(theme: .light, localize: { $0 }) }, frame: frame, bubbleShape: .direct))
        content.addSubview(list.view)
        list.set(newestFirst: [quoteItem], animated: false, drawnWidth: .init(points: frame.width, epoch: 1, isSettled: true))
        let view = try XCTUnwrap(list.loomView), qKey = list.key(for: quoteItem), qRect = try XCTUnwrap(list.drawnRowRect(key: qKey))
        let target = try XCTUnwrap(list.floatingMessageTarget(atWindowPoint: view.convert(CGPoint(x: qRect.midX, y: qRect.midY), to: nil)))
        XCTAssertTrue(target.message.id == quoteMsg.id && target.bubble != nil)
        let bubble = quoteItem.drawnBubbleFrame(rowWidth: qRect.width).offsetBy(dx: qRect.minX + list.drawnOffset(qKey), dy: qRect.minY)
        let outline = view.convert(target.rect, from: nil)
        XCTAssertEqual(outline.minX, bubble.minX - 2.5, accuracy: 0.5); XCTAssertEqual(outline.width, bubble.width + 5, accuracy: 0.5); XCTAssertLessThan(outline.width, qRect.width)

        func sendRow(_ ns: Int32, _ id: Int32, _ flags: MessageFlags, _ read: Bool, edited: Bool = false) throws -> ChatCompactTextItem {
            let ts: Int32 = edited ? 1_800_000_060 : 1_800_000_000
            let m = makeChatTestMessage(stableId: 1, id: MessageId(peerId: peer.id, namespace: ns, id: id), timestamp: ts, flags: flags, author: me, text: "test", attributes: edited ? [EditedMessageAttribute(date: ts, isHidden: false)] : [], peers: SimpleDictionary([peer.id: peer, me.id: me]))
            return try XCTUnwrap(prepareRows([.MessageEntry(m, m.index, read, .bubble, .Full(rank: nil, rankType: .none, header: .normal), nil, .init())], interaction: interaction).first as? ChatCompactTextItem)
        }
        let pending = try sendRow(Namespaces.Message.Local, 1, [.Unsent], false), confirmed = try sendRow(Namespaces.Message.Cloud, 2, [], true), updated = try sendRow(Namespaces.Message.Cloud, 2, [], true, edited: true)
        let flightList = try XCTUnwrap(ChatLoomHistoryList(context: context, environment: LoomUIEnvironment { LoomUIContext(theme: .light, localize: { $0 }) }, frame: frame, bubbleShape: .direct))
        flightList.set(newestFirst: [pending], animated: false, drawnWidth: .init(points: frame.width, epoch: 1, isSettled: true))
        let fKey = flightList.key(for: pending)
        flightList.set(newestFirst: [confirmed], animated: false)
        func flightLayers() throws -> [CALayer] {
            let row = try XCTUnwrap(flightList.realizedRowElement(key: fKey))
            guard case let .record(rec)? = flightList.drawnRows.registration(for: fKey)?.value else { return [] }
            let sent = try XCTUnwrap(rec["state"]?.asString), read = try XCTUnwrap(rec["read"]?.asString)
            var found: [String: CALayer] = [:]
            row.forEachDescendant { part in
                guard let layer = part.renderObject as? CALayer else { return }
                if case let .record(span)? = part.style.spans.asList?.first, span["text"]?.asString == "test" { found["body"] = layer }
                else if part.style.image == sent || part.style.image == read { found[part.style.image] = layer }
            }
            return try ["body", sent, read].map { try XCTUnwrap(found[$0], $0) }
        }
        let landed = try flightLayers()
        flightList.set(newestFirst: [updated], animated: false, morphing: [updated.stableId])
        let refreshed = try flightLayers()
        XCTAssertTrue(zip(landed, refreshed).allSatisfy { $0 === $1 })
        for layer in landed + refreshed {
            XCTAssertTrue(layer.opacity == 1 && layer.animation(forKey: kCATransition) == nil && !(layer.animationKeys() ?? []).contains { (layer.animation(forKey: $0) as? CAPropertyAnimation)?.keyPath == "opacity" })
        }

        TelegramUtilsHooks.install(.init(isLite: { _ in false }))
        let vFile = makeChatTestMediaFile(fileId: MediaId(namespace: Namespaces.Media.LocalFile, id: 51), resource: LocalFileMediaResource(fileId: 51), mimeType: "video/mp4", size: 1024, attributes: [.Video(duration: 3, size: PixelDimensions(width: 320, height: 240), flags: [], preloadSize: nil, coverTime: nil, videoCodec: nil)])
        let vCfg = ChatLoomVisualPlayerConfig(source: ChatLoomVisualStore.playerPrefix + "51", file: vFile, reference: .standalone(media: vFile), postbox: context.account.postbox, corners: LoomImageOptions(), fill: false, protected: false)
        let staying = ChatLoomVisualPlayerLayer(store: ChatLoomVisualStore(owner: nil), config: vCfg), passing = ChatLoomVisualPlayerLayer(store: ChatLoomVisualStore(owner: nil), config: vCfg)
        staying.setPlayable(true); XCTAssertTrue(staying.layer.sublayers?.isEmpty ?? true)
        passing.setPlayable(true); passing.setPlayable(false)
        RunLoop.main.run(until: Date().addingTimeInterval(0.35))
        XCTAssertEqual(staying.layer.sublayers?.count, 1); XCTAssertTrue(passing.layer.sublayers?.isEmpty ?? true)

        let eWin = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 200, height: 100), styleMask: [.borderless], backing: .buffered, defer: false)
        eWin.isReleasedWhenClosed = false; defer { eWin.close() }
        let eView = NSView(frame: NSRect(origin: .zero, size: eWin.frame.size)); eView.wantsLayer = true; eWin.contentView = eView
        let sFrame = CGRect(x: 42, y: 18, width: 16, height: 16)
        CATransaction.begin(); CATransaction.setDisableActions(true)
        let sticker = InlineStickerItemLayer(account: context.account, inlinePacksContext: nil, emoji: .init(fileId: 1, file: nil, emoji: ""), size: sFrame.size, playPolicy: .playCount(2), checkStatus: true)
        sticker.frame = sFrame; try XCTUnwrap(eView.layer).addSublayer(sticker)
        CATransaction.commit(); CATransaction.flush()
        XCTAssertEqual(try XCTUnwrap(sticker.presentation()).frame, sFrame); XCTAssertNil(sticker.animation(forKey: "position"))
    }

    func testPhotoAndAlbumVisualRowsAcrossHistoryModesAndCaptions() throws {
        let context = try sharedCardAccount()
        context.reactions.installAvailable(AvailableReactions(hash: 0, reactions: []))
        let peer = user(PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(2)), name: "Recipient"), author = user(context.peerId, name: "Sender")
        let reaction: MessageReaction.Reaction = .custom(1)
        let modeCases: [(ChatMode, Int32, Int32, MessageFlags)] = [
            (.history, Namespaces.Message.Cloud, 1_800_000_000, []), (.preview, Namespaces.Message.Cloud, 1_800_000_000, []),
            (.pinned, Namespaces.Message.Cloud, 1_800_000_000, []), (.scheduled, Namespaces.Message.ScheduledCloud, 1_800_000_000, []),
            (.scheduled, Namespaces.Message.ScheduledLocal, scheduleWhenOnlineTimestamp, [.Unsent])
        ]
        for (mode, ns, ts, flags) in modeCases {
            let interaction = ChatInteraction(chatLocation: .peer(peer.id), context: context, mode: mode)
            let attrs: [MessageAttribute] = (mode == .history || mode == .preview) ? [ReactionsMessageAttribute(canViewList: true, isTags: false, reactions: [.init(value: reaction, count: 1, chosenOrder: 0)], recentPeers: [], topPeers: [])] : []
            for render: ChatItemRenderType in [.bubble, .list] {
                let g = MessageGroupInfo(stableId: 2)
                let rows = prepareRows([photoEntry(1, peer: peer, author: author, namespace: ns, timestamp: ts, flags: flags, renderType: render, attributes: attrs), .groupedPhotos([2, 3].map { photoEntry($0, peer: peer, author: author, namespace: ns, timestamp: ts, flags: flags, renderType: render, group: g, attributes: attrs) }, groupInfo: g)], interaction: interaction).compactMap { $0 as? ChatCompactMediaItem }
                XCTAssertEqual(rows.map { $0.visualCells.count }.sorted(), [1, 2])
                for row in rows {
                    XCTAssertTrue(row.visualCells.allSatisfy { $0.parameters.automaticDownloadFunc($0.message) })
                    if !attrs.isEmpty, render == .bubble || row.visualCells.count == 1 {
                        XCTAssertEqual(row.reactionsLayout?.reactions.map(\.value.value), [reaction])
                        if mode == .preview { row.reactionsLayout?.reactions.first?.action(reaction, false) }
                    }
                    if mode == .scheduled { XCTAssertTrue(row.geometry.read == nil && row.sending == flags.contains(.Unsent) && !row.date.attributedString.string.isEmpty) }
                }
            }
        }

        let channelId = PeerId(namespace: Namespaces.Peer.CloudChannel, id: ._internalFromInt64Value(2))
        let channel = makeChatTestChannel(id: channelId, title: "Photo Channel", info: .broadcast(.init(flags: [])))
        let chInteraction = ChatInteraction(chatLocation: .peer(channelId), context: context, mode: .history)
        let g = MessageGroupInfo(stableId: 12), ids = Array(Int32(1)...7), captions: [Int32: String] = [2: "First caption", 5: "Another caption"]
        for hasViews in [true, false] {
            let attrs: [MessageAttribute] = hasViews ? [ViewCountMessageAttribute(count: 101)] : []
            for render: ChatItemRenderType in [.bubble, .list] {
                let album = ChatHistoryEntry.groupedPhotos(ids.map { photoEntry($0, peer: channel, author: channel, namespace: Namespaces.Message.Cloud, timestamp: 1_800_000_000, flags: [.Incoming], renderType: render, group: g, attributes: attrs, text: captions[$0] ?? "") }, groupInfo: g)
                let row = try XCTUnwrap(prepareRows([album], interaction: chInteraction).first as? ChatCompactMediaItem)
                XCTAssertEqual(row.visualCells.map { $0.message.id.id }, ids)
                XCTAssertTrue(row.visualCells.allSatisfy { !$0.frame.isEmpty } && row.captionMessage?.id.id == 2 && row.caption?.attributedString.string == captions[2] && row.messages.first { $0.id.id == 5 }?.text == captions[5] && ((row.mediaChrome?.channel ?? row.listChrome?.channel) != nil) == hasViews)
            }
        }
    }

    func prepareRows(_ entries: [ChatHistoryEntry], interaction: ChatInteraction, visibleRows: NSRange? = nil, width: CGFloat = 460) -> [HostedRowItem] {
        let history = ChatHistoryView(originalView: nil, filteredEntries: entries.map { ChatWrappedEntry(appearance: .init(entry: $0, appearance: appAppearance), tag: nil, commentDiscussionGroupId: nil) }, theme: theme, locationInput: .init(content: .Initial(count: entries.count, scrollPosition: nil), chatLocation: interaction.chatLocation, tag: nil, id: 0))
        var rows: [HostedRowItem] = []
        ChatHistoryRowBuilder(from: nil, to: history, change: .init(type: .Initial(fadeIn: false)), opens: true, visible: visibleRows, size: CGSize(width: width, height: 500), interaction: interaction)
            .build { transition, _, _ in rows += transition.inserted.map(\.1) }
        return rows
    }

    func user(_ id: PeerId, name: String) -> TelegramUser { makeChatTestUser(id: id, firstName: name) }

    private func photoEntry(_ id: Int32, peer: Peer, author: Peer, namespace: Int32, timestamp: Int32, flags: MessageFlags, renderType: ChatItemRenderType, group: MessageGroupInfo? = nil, attributes: [MessageAttribute] = [], text: String = "") -> ChatHistoryEntry {
        let image = TelegramMediaImage(imageId: MediaId(namespace: Namespaces.Media.LocalImage, id: Int64(id)), representations: [TelegramMediaImageRepresentation(dimensions: PixelDimensions(width: 480, height: 320), resource: LocalFileMediaResource(fileId: Int64(id)), progressiveSizes: [], immediateThumbnailData: nil)], immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: [])
        var peers: [PeerId: Peer] = [peer.id: peer]; peers[author.id] = author
        let message = makeChatTestMessage(stableId: UInt32(id), id: MessageId(peerId: peer.id, namespace: namespace, id: id), groupingKey: group.map { Int64($0.stableId) }, groupInfo: group, timestamp: timestamp, flags: flags, author: author, text: text, attributes: attributes, media: [image], peers: SimpleDictionary(peers))
        return .MessageEntry(message, message.index, true, renderType, .Short(rank: nil, rankType: .none, header: .short), nil, .init())
    }

    func openAccount(at root: String) throws -> MediaModeTestContext {
        _ = Self.initializeAccountEnvironment
        let manager = AccountManager<TelegramAccountManagerTypes>(basePath: root + "/accounts", isTemporary: false, isReadOnly: false, useCaches: true, removeDatabaseOnError: true, accessChallenge: AccountManagerAccessChallenge(prepare: { _ in }, resolve: { data, _ in data }, finishInitialization: {}))
        let peerId = PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(1))
        let encryption = ValueBoxEncryptionParameters(forceEncryptionIfNoSet: false, key: ValueBoxEncryptionParameters.Key(data: Data(repeating: 7, count: 32))!, salt: ValueBoxEncryptionParameters.Salt(data: Data(repeating: 9, count: 16))!)
        let arguments = NetworkInitializationArguments(apiId: 1, apiHash: "", languagesCategory: "macos", appVersion: "ChatUITests", voipMaxLayer: 92, voipVersions: [], appData: .single(nil), externalRequestVerificationStream: .single([:]), externalRecaptchaRequestVerification: { _, _ in .complete() }, autolockDeadine: .single(nil), encryptionProvider: OpenSSLEncryptionProvider(), deviceModelName: nil, useBetaFeatures: false, isICloudEnabled: false, networkEngineFactory: MediaModeOfflineEngine())
        let auxiliary = AccountAuxiliaryMethods(fetchResource: { _, _, _, _ in nil }, fetchResourceMediaReferenceHash: { _ in .single(nil) }, prepareSecretThumbnailData: { _ in nil }, backgroundUpload: { _, _, _ in .single(nil) })
        let ready = expectation(description: "Open offline account")
        var context: MediaModeTestContext?
        let disposable = (manager.transaction { transaction -> AccountRecordId in
            let proxy = ProxyServerSettings(host: "127.0.0.1", port: 9, connection: .socks5(username: nil, password: nil))
            transaction.updateSharedData(SharedDataKeys.proxySettings, { _ in PreferencesEntry(ProxySettings(enabled: true, servers: [proxy], activeServer: proxy, useForCalls: false)) })
            let attributes: [TelegramAccountManagerTypes.Attribute] = [.environment(AccountEnvironmentAttribute(environment: .test))]
            let id = transaction.createRecord(attributes)
            transaction.updateRecord(id, { _ in AccountRecord(id: id, attributes: attributes, temporarySessionId: nil) })
            return id
        } |> mapToSignal { id in
            openPostbox(basePath: root + "/" + accountRecordIdPathName(id) + "/postbox", seedConfiguration: telegramPostboxSeedConfiguration, encryptionParameters: encryption, timestampForAbsoluteTimeBasedOperations: 0, isMainProcess: true, isTemporary: false, isReadOnly: false, useCopy: false, useCaches: true, removeDatabaseOnError: true)
            |> mapToSignal { result -> Signal<AccountRecordId, NoError> in
                guard case let .postbox(postbox) = result else { return .complete() }
                return postbox.transaction { transaction -> AccountRecordId in
                    transaction.setState(AuthorizedAccountState(isTestingEnvironment: true, masterDatacenterId: 2, peerId: peerId, state: nil, invalidatedChannels: []))
                    return id
                }
            } |> take(1)
        } |> mapToSignal { id in
            accountWithId(accountManager: manager, networkArguments: arguments, id: id, encryptionParameters: encryption, supplementary: false, isSupportUser: false, rootPath: root, beginWithTestingEnvironment: true, backupData: nil, auxiliaryMethods: auxiliary, shouldKeepAutoConnection: false)
        } |> deliverOnMainQueue).start(next: { result in
            guard case let .authorized(account) = result, context == nil else { return }
            context = MediaModeTestContext(account: account, accountManager: manager)
            ready.fulfill()
        })
        wait(for: [ready], timeout: 15); disposable.dispose()
        return try XCTUnwrap(context)
    }
}

enum OfflineRequests {
    static var received: ((NetworkEngineRequest) -> Void)?
}

private final class MediaModeOfflineEngine: NetworkEngineFactory, NetworkEngine {
    let kind: NetworkEngineKind = .rust
    var supportsWebProxy: Bool { true }
    func makeEngine(context: MTContext) -> NetworkEngine { self }
    func makeSession(datacenterId: Int, role: NetworkEngineSessionRole, usageCalculationInfo: MTNetworkUsageCalculationInfo?, delegate: NetworkEngineSessionDelegate?) -> NetworkEngineSession { MediaModeOfflineSession(datacenterId: datacenterId) }
}

private final class MediaModeOfflineSession: NetworkEngineSession, NetworkEngineRequestService {
    let datacenterId: Int
    var requestService: NetworkEngineRequestService { self }
    init(datacenterId: Int) { self.datacenterId = datacenterId }
    func add(_ request: NetworkEngineRequest) -> Disposable {
        OfflineRequests.received?(request)
        return EmptyDisposable
    }
    func setPaused(_ paused: Bool) {}
    func setOnline(_ online: Bool) {}
    func awaitLaunchLead() {}
    func addUpdateSink(_ sink: NetworkEngineUpdateSink) {}
    func stop() {}
}

private final class ReadTopic: ChatLocationContextHolder {
    let location: ChatLocation
    init(_ location: ChatLocation) { self.location = location }
}

class MediaModeTestContext: AccountContextProtocol, SharedAccountContextProtocol, ChatThemesContextProviding, CaptureExclusionContextProviding, FetchManagerContextProviding, ReactionsContextProviding, DiceCacheContextProviding, InlineStickersContextProviding {
    let account: Account
    let accountManager: AccountManager<TelegramAccountManagerTypes>
    lazy var engine = TelegramEngine(account: account)
    var chatEnvironment: LoomUIEnvironment {
        ChatLoomScreens.register()
        return LoomUIEnvironment { LoomUIContext(theme: .light, localize: { $0 }) }
    }
    var sharedContext: MediaModeTestContext { self }
    var peerId: PeerId { account.peerId }
    var myPeer: Peer?
    var playbackWindow: Window?
    var hostWindow: PlatformWindow { if let playbackWindow { return playbackWindow }; fatalError() }
    var isPremium: Bool { false }
    var isSupport: Bool { false }
    var isExternal: Bool { true }
    var timeDifference: TimeInterval { 0 }
    var appConfiguration: AppConfiguration { .defaultValue }
    var limitConfiguration: LimitsConfiguration { .defaultValue }
    var peerNameColors: PeerNameColors { .defaultValue }
    var meUrlPrefix: String { "https://t.me/" }
    var meUrlDisplayPrefix: String { "t.me/" }
    var meUrlHost: String { "t.me" }
    var layout = SplitViewState.dual { didSet { layoutHandler.set(layout) } }
    private let layoutHandler = ValuePromise<SplitViewState>(ignoreRepeated: true)
    var timestamp: Int32 { Int32(Date().timeIntervalSince1970) }
    var contentSettings: ContentSettings { .default }
    var isCurrent: Bool { true }
    var recentlyUserPeerIds: Signal<[PeerId], NoError> { .single([]) }
    let cancelGlobalSearch = ValuePromise<Bool>(false)
    weak var navigation: LoomNavigationHost?
    lazy var bindings = AccountContextBindings(rootNavigation: { [unowned self] in navigation! })
    var isFrozen: Bool { false }
    lazy var peerChannelMemberCategoriesContextsManager = PeerChannelMemberCategoriesContextsManager(engine, account: account)
    var premiumLimits: PremiumLimitConfig { PremiumLimitConfig(appConfiguration: appConfiguration) }
    var premiumOrder: PremiumPromoOrder { fatalError() }
    let globalPeerHandler = Promise<ChatLocation?>(nil)
    let globalForumId = ValuePromise<PeerId?>(nil)
    var globalLocationId: ChatLocation? { nil }
    lazy var diceCache = DiceCache(postbox: account.postbox, engine: engine)
    let captureExclusionManager = CaptureExclusionManager()
    var autoplayMedia: AutoplayMediaPreferences { .defaultSettings }
    var chatThemes: Signal<[(ChatTheme, TelegramPresentationTheme)], NoError> { .single([]) }
    var layoutValue: Signal<SplitViewState, NoError> { layoutHandler.get() }
    var isInGlobalSearch = false
    var stickerSettings: StickerSettings { .defaultSettings }
    var emojiGameInfo: EmojiGameInfo { fatalError() }
    var audioTranscriptionTrial: AudioTranscription.TrialState { .defaultValue }
    private let emptyInlinePacksContext = InlineStickersContext(unusedLimit: 0) { _ in .single([:]) }
    var inlinePacksContext: InlineStickersContext { emptyInlinePacksContext }
    var giftAuctionsManager: GiftAuctionsManager { fatalError() }
    var debug: Bool { false }
    var privacy: Signal<AccountPrivacySettings?, NoError> { .single(nil) }
    var premiumProductsAndPrice: ([PremiumGiftProduct], (Int64, NSDecimalNumber)) { fatalError() }
    var emoticonThemes: [(ChatTheme, TelegramPresentationTheme)] { [] }
    var temporaryPassword: String? { nil }
    var premiumIsBlocked: Bool { false }
    var contentConfig = ContentSettingsConfiguration.default
    lazy var fetchManager: FetchManager = FetchManagerImpl(postbox: account.postbox, storeManager: nil)
    var inAppPurchaseManager: any InAppPurchaseManagerProtocol { fatalError() }
    lazy var starsContext = engine.payments.peerStarsContext()
    lazy var tonContext = engine.payments.peerTonContext()
    var starsSubscriptionsContext: StarsSubscriptionsContext { fatalError() }
    lazy var reactions = Reactions(engine)
    var activeSessionsContext: ActiveSessionsContext { fatalError() }
    lazy var blockedPeersContext = BlockedPeersContext(account: account, subject: .blocked)
    var webSessions: WebSessionsContext { fatalError() }
    var isKeyWindow: Signal<Bool, NoError> { .single(playbackWindow?.isKeyWindow == true) }
    private(set) var reads: [(location: ChatLocation, index: MessageIndex)] = []
    var appEncryptionValue: AppEncryptionParameters { fatalError() }
    var activeAccounts: Signal<(primary: Account?, accounts: [(AccountRecordId, Account, Int32)], currentAuth: UnauthorizedAccount?), NoError> { .never() }
    var activeAccountsWithInfo: Signal<(primary: AccountRecordId?, accounts: [AccountWithInfo]), NoError> { .never() }
    var baseSettings: BaseApplicationSettings { .defaultSettings }
    var baseApplicationSettings: Signal<BaseApplicationSettings, NoError> { .single(baseSettings) }
    var hasActiveCall: Bool { false }
    var callStatusBarMenuItems: (() -> [ContextMenuItem])?

    init(account: Account, accountManager: AccountManager<TelegramAccountManagerTypes>) { self.account = account; self.accountManager = accountManager }

    func chatLocationInput(for location: ChatLocation, contextHolder: Atomic<ChatLocationContextHolder?>) -> ChatLocationInput { .peer(peerId: location.peerId, threadId: location.threadId) }
    func chatLocationOutgoingReadState(for location: ChatLocation, contextHolder: Atomic<ChatLocationContextHolder?>) -> Signal<MessageId?, NoError> { .single(nil) }
    func chatLocationUnreadCount(for location: ChatLocation, contextHolder: Atomic<ChatLocationContextHolder?>) -> Signal<Int, NoError> { .single(0) }
    func applyMaxReadIndex(for location: ChatLocation, contextHolder: Atomic<ChatLocationContextHolder?>, messageIndex: MessageIndex) {
        let holder = location.threadId == nil ? nil : contextHolder.modify { $0 ?? ReadTopic(location) } as? ReadTopic
        reads.append((holder?.location ?? location, messageIndex))
    }
    func addRecentlyUsedPeer(peerId: PeerId) {}
    func updateMessagesPrivacy(noPaidMessages: SelectivePrivacySettings, globalSettings: GlobalPrivacySettings) {}
    func currencyContext(_ currency: CurrencyAmount.Currency) -> StarsContext { fatalError() }
    func setTemporaryPwd(_ password: String) {}
    func resetTemporaryPwd() {}
    func isLite(_ key: LiteModeKey) -> Bool { false }
    func beginNewAuth(testingEnvironment: Bool) {}
    func switchToAccount(id: AccountRecordId, action: LaunchNavigation?) {}
    func dropCrossCall() {}
    func endCurrentCall() -> Signal<Bool, NoError> { .single(false) }
    func endGroupCall(terminate: Bool) -> Signal<Bool, NoError> { .single(false) }
    func updateStatusBarImage(_ image: CGImage?, isTemplate: Bool) {}
}
