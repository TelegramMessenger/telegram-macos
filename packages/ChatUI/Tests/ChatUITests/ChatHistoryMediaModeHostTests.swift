import BuildConfig
import Foundation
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
import Postbox; import SwiftSignalKit
import TelegramContext; import TelegramCore; import TelegramTheme; import TelegramUtils
import FoundationUtils; import Colors
import InputView
import XCTest
@testable import ChatUI

private let gramTransfer = TelegramMediaAction(action: .gramTransfer(amount: 100_000_000, peerAddress: "UQBvW8Z5huBkMJYdnfAEM5JqTNkuWX3diqYENkWsIL0XggGG", transactionId: "test-transfer", comment: nil, commentEncrypted: false))
private let gramRate = ChatHistoryEntryData(nil, .init(walletFiatRate: .init(unitsPerGram: 1, currencySymbol: "$")))

extension ChatHistoryMediaModeTests {
    func testArticleSlideshowMountsAndReusesTheMediaViewDirectly() throws {
        let context = try sharedCardAccount()
        let parent = makeChatTestMessage(stableId: 1, id: MessageId(peerId: context.peerId, namespace: Namespaces.Message.Cloud, id: 1), timestamp: 0)
        let webpage = TelegramMediaWebpage(webpageId: MediaId(namespace: 0, id: 0), content: .Pending(0, nil))
        let articleMedia = InstantPageMedia(index: 7, media: webpage, webpage: webpage, url: nil, caption: nil, credit: nil)
        let size = NSSize(width: 320, height: 180)
        let pager = try XCTUnwrap(ArticleSlides.make(frame: CGRect(origin: .zero, size: size)))
        let slider = try XCTUnwrap(ArticleSlides.of(pager))
        let installed = ChatMessageContentHooks.makeMediaView
        var created: [ChatLoomMediaView] = []
        let makeMediaView: (CGRect) -> (any ChatMediaHostView)? = { frame in
            guard let media = ChatLoomMediaView(frame: frame) else { return nil }
            created.append(media); return media
        }
        ChatMessageContentHooks.makeMediaView = makeMediaView
        defer { slider.clean(); ChatMessageContentHooks.makeMediaView = installed }

        func configure() {
            slider.configure(medias: [articleMedia], context: context, config: { media, _, _, _ in (parent, ChatMediaLayoutParameters(presentation: .Empty, media: media, automaticDownload: false)) }, size: size)
        }
        func mountedMedia() -> LoomPlatformView? {
            var mounted: LoomPlatformView?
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
        ChatMessageContentHooks.makeMediaView = { _ in nil }
        configure()
        XCTAssertTrue(mountedMedia() == nil && pager.currentMediaIndex == 7)
        ChatMessageContentHooks.makeMediaView = makeMediaView
        configure()
        XCTAssertTrue(created.count == 2 && mountedMedia() === created.last?.view && pager.currentMediaIndex == 7)
    }

    func testGramTransferReactionsStandUnderTheCard() throws {
        let context = try sharedCardAccount(), wallet = ChatHistoryUIHooks.wallet
        defer { ChatHistoryUIHooks.wallet = wallet }
        context.reactions.installAvailable(AvailableReactions(hash: 0, reactions: []))
        let peer = user(PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(2)), name: "Recipient"), author = user(context.peerId, name: "Sender")
        let seeded = expectation(description: "seed")
        let seed = context.account.postbox.transaction { $0.updatePeersInternal([author, peer], update: { _, u in u }) }.start(completed: { seeded.fulfill() })
        wait(for: [seeded], timeout: 5); seed.dispose()

        let interaction = ChatInteraction(chatLocation: .peer(peer.id), context: context, mode: .history)
        let reaction = ReactionsMessageAttribute(canViewList: true, isTags: false, reactions: [.init(value: .custom(1), count: 1, chosenOrder: 0)], recentPeers: [], topPeers: [])
        for render: ChatItemRenderType in [.bubble, .list] {
            ChatHistoryUIHooks.wallet = ChatHistoryWalletHooks()
            let entries = [false, true].enumerated().map { idx, has -> ChatHistoryEntry in
                let m = makeChatTestMessage(stableId: UInt32(idx + 1), id: MessageId(peerId: peer.id, namespace: Namespaces.Message.Cloud, id: Int32(idx + 1)), timestamp: 1_800_000_000, author: author, attributes: has ? [reaction] : [], media: [gramTransfer], peers: SimpleDictionary([peer.id: peer, author.id: author]))
                return .MessageEntry(m, m.index, true, render, .Full(rank: nil, rankType: .none, header: .normal), nil, gramRate)
            }
            let width: CGFloat = 1600, rows = prepareRows(entries, interaction: interaction, width: width).compactMap { $0 as? ChatLoomHistoryServiceItem }
            let plain = try XCTUnwrap(rows.first { $0.message?.id.id == 1 }), reacted = try XCTUnwrap(rows.first { $0.message?.id.id == 2 })
            XCTAssertNil(plain.reactionsLayout)
            XCTAssertEqual(reacted.height, plain.height + (try XCTUnwrap(reacted.reactionsLayout).size.height))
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
            ChatHistoryUIHooks.wallet = nil
            let bare = try prepareRows(entries, interaction: interaction, width: width).compactMap { $0 as? ChatLoomHistoryServiceItem }.map { try XCTUnwrap(ChatLoomDrawnService.service($0, width: width)) }
            XCTAssertTrue(bare.count == 2 && bare.filter { $0.families.contains(.reactions) }.count == 1 && !bare.flatMap(\.layers).contains { if case .walletTransfer = $0 { return true }; return false })
        }
    }

    func testTheGramCardOpensTheMenuAtBothEdges() throws {
        final class MountedCard: LoomNativeControl {
            let view = LoomPlatformView()
            var mountHost: LoomHost { view }
            func update(_ element: Element, theme: LoomTheme, animated: Bool) {}
        }
        let context = try sharedCardAccount(), wallet = ChatHistoryUIHooks.wallet
        ChatHistoryUIHooks.wallet = ChatHistoryWalletHooks(); defer { ChatHistoryUIHooks.wallet = wallet }
        let peer = user(PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(2)), name: "Recipient"), author = user(context.peerId, name: "Sender")
        let interaction = ChatInteraction(chatLocation: .peer(peer.id), context: context, mode: .history), media = gramTransfer, rateData = gramRate
        let menuRow = try XCTUnwrap(prepareRows([.MessageEntry(cardMessage(chat: peer, media: [media], peers: [author]), cardMessage(chat: peer, media: [media], peers: [author]).index, true, .list, .Full(rank: nil, rankType: .none, header: .normal), nil, rateData)], interaction: interaction).first as? ChatLoomHistoryServiceItem)
        let frame = CGRect(x: 0, y: 0, width: 460, height: 260), window = UITestBootstrap.window(size: frame.size, deferred: false); defer { window.close() }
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
            let event = window.mouseEvent(.rightMouseDown, at: loc)
            let presented = expectation(description: "menu")
            LoomAppMenuHooks.customPresenter = { _, options in
                guard let click = options.event else { return false }
                #if canImport(AppKit)
                XCTAssertTrue(click === event.native())
                #endif
                XCTAssertEqual(click.locationInWindow, loc)
                presented.fulfill()
                return true
            }
            if !list.handleNative(event) {
                #if canImport(AppKit)
                root.rightMouseDown(with: try XCTUnwrap(event.native()))
                #else
                root.rightMouseDown(with: try XCTUnwrap(event.loomEvent))
                #endif
            }
            wait(for: [presented], timeout: 5)
        }
    }

    func testWidgetCaptionsStandBesideTheWidget() throws {
        let context = try sharedCardAccount()
        let peer = user(PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(2)), name: "Peer")
        let interaction = ChatInteraction(chatLocation: .peer(peer.id), context: context, mode: .history)

        let widget = TelegramMediaWidget(width: 300, height: 120, payload: Data([0x78, 0x9c, 0x03, 0x00, 0x00, 0x00, 0x00, 0x01]))
        for (idx, caption) in ["", "Caption below", "Caption above"].enumerated() {
            let m = makeChatTestMessage(stableId: UInt32(idx + 1), id: MessageId(peerId: peer.id, namespace: Namespaces.Message.Cloud, id: Int32(idx + 1)), timestamp: 1_800_000_000, flags: [.Incoming], author: peer, text: caption, attributes: idx == 2 ? [InvertMediaMessageAttribute()] : [], media: [widget], peers: SimpleDictionary([peer.id: peer]))
            let item = try XCTUnwrap(prepareRows([.MessageEntry(m, m.index, true, .bubble, .Full(rank: nil, rankType: .none, header: .normal), nil, .init())], interaction: interaction).first as? ChatCompactWidgetMediaItem)
            let drawn = try XCTUnwrap(ChatLoomVisualBubble.makeCompact(item, key: idx + 1, store: ChatLoomVisualStore(owner: nil), textOffset: 0))
            XCTAssertTrue(drawn.widget?.source == "chatwidget:\(idx + 1)" && drawn.widget?.frame == item.geometry.media && drawn.widget?.frame.size == CGSize(width: 300, height: 120) && drawn.cells.isEmpty && (drawn.pill != nil) == (idx != 1))
            if idx == 0 { XCTAssertNil(item.geometry.caption) } else if idx == 1 { XCTAssertGreaterThanOrEqual(try XCTUnwrap(item.geometry.caption).minY, item.geometry.media.maxY) } else { XCTAssertLessThanOrEqual(try XCTUnwrap(item.geometry.caption).maxY, item.geometry.media.minY) }
        }
    }

    func testTheDropTargetIsTheBubbleOfTheMessage() throws {
        let context = try sharedCardAccount(), peer = user(PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(2)), name: "Peer")
        let interaction = ChatInteraction(chatLocation: .peer(peer.id), context: context, mode: .history)
        let quoteMsg = makeChatTestMessage(stableId: 1, id: MessageId(peerId: peer.id, namespace: Namespaces.Message.Cloud, id: 10), timestamp: 1_800_000_000, flags: [.Incoming], author: peer, text: "Message to quote", peers: SimpleDictionary([peer.id: peer]))
        let quoteItem = try XCTUnwrap(prepareRows([.MessageEntry(quoteMsg, quoteMsg.index, true, .bubble, .Full(rank: nil, rankType: .none, header: .normal), nil, .init())], interaction: interaction).first as? ChatCompactTextItem)
        let frame = CGRect(x: 0, y: 0, width: 460, height: 160)
        let window = UITestBootstrap.window(size: frame.size, deferred: false); defer { window.close() }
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
    }

    func testAPreviewPlaysOnlyWhenItStaysOnTheScreen() throws {
        let context = try sharedCardAccount()
        let vFile = makeChatTestMediaFile(fileId: MediaId(namespace: Namespaces.Media.LocalFile, id: 51), resource: LocalFileMediaResource(fileId: 51), mimeType: "video/mp4", size: 1024, attributes: [.Video(duration: 3, size: PixelDimensions(width: 320, height: 240), flags: [], preloadSize: nil, coverTime: nil, videoCodec: nil)])
        let vCfg = ChatLoomVisualPlayerConfig(source: ChatLoomVisualStore.playerPrefix + "51", file: vFile, reference: .standalone(media: vFile), postbox: context.account.postbox, corners: LoomImageOptions(), fill: false, protected: false)
        let staying = ChatLoomVisualPlayerLayer(store: ChatLoomVisualStore(owner: nil), config: vCfg), passing = ChatLoomVisualPlayerLayer(store: ChatLoomVisualStore(owner: nil), config: vCfg)
        staying.setPlayable(true); XCTAssertTrue(staying.layer.sublayers?.isEmpty ?? true)
        passing.setPlayable(true); passing.setPlayable(false)
        RunLoop.main.run(until: Date().addingTimeInterval(0.35))
        XCTAssertEqual(staying.layer.sublayers?.count, 1); XCTAssertTrue(passing.layer.sublayers?.isEmpty ?? true)
    }
}
