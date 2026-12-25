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

extension ChatHistoryMediaModeTests {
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
}
