import AppKit
import XCTest
import ChatCompactRows
import ChatCore
import ChatDrawnRows
import ChatHistoryModel
import HostedRows
import InputDataUI
@_spi(LoomBench) import LoomUI
import Postbox
import TelegramCore
import TelegramTheme
import TelegramUtils
import LoomAppKit; import FoundationUtils; import Colors
@testable import ChatUI

private let channelId = PeerId(namespace: Namespaces.Peer.CloudChannel, id: ._internalFromInt64Value(1))
private let discussionId = PeerId(namespace: Namespaces.Peer.CloudChannel, id: ._internalFromInt64Value(2))

final class ChatHistoryChannelCommentsTests: XCTestCase {
    override func setUp() {
        super.setUp()
        UITestBootstrap.install()
    }

    func testCommentsLayoutDiscussionTransitionsAndNewsEligibility() throws {
        applyMacEnglishStrings()
        let message = try XCTUnwrap(makeEntry(id: 1, hasThread: true, commentCount: 5).message)
        var original = ChatCompactChrome.Layout(chat: .channel, peer: nil, header: nil, avatarInset: 0)
        original.comments = try XCTUnwrap(ChatCompactChrome.comments(message, isLoading: false, presentation: theme))
        var copy = original
        copy.comments = nil
        XCTAssertEqual(copy.insets.commentsHeight, 0)
        XCTAssertEqual(original.insets.commentsHeight, ChatCompactChrome.Comments.height)
        XCTAssertEqual(original.comments?.count, 5)

        let post = makeEntry(id: 1, hasThread: true)
        let unrelated = makeEntry(id: 2, hasThread: false)
        let unlinked = [post, unrelated].map { wrapped($0, discussion: .known(nil)) }
        let linked = [post, unrelated].map { wrapped($0, discussion: .known(discussionId)) }
        for (previous, current, visible) in [(unlinked, linked, true), (linked, unlinked, false)] {
            let (deleted, inserted, updated) = entryChanges(previous, right: current, id: \.stableId, reversed: true) { $0 }
            XCTAssertTrue(deleted.isEmpty && inserted.isEmpty)
            XCTAssertEqual(updated.map { $0.1.stableId }, [post.stableId])
            XCTAssertEqual(updated.first?.1.channelCommentButton, visible)
        }
        let pending = wrapped(post, discussion: .unknown)
        XCTAssertEqual(pending.channelCommentButton, true)
        XCTAssertEqual(wrapped(post, discussion: .known(discussionId)), pending)

        let entities = TextEntitiesMessageAttribute(entities: [
            .init(range: 0..<19, type: .Url), .init(range: 20..<26, type: .BlockQuote(isCollapsed: false)),
            .init(range: 27..<31, type: .Code), .init(range: 32..<35, type: .Pre(language: nil)), .init(range: 36..<43, type: .Spoiler)
        ])
        let newsPost = try XCTUnwrap(makeEntry(id: 1, hasThread: true, text: "https://example.com\nquoted\ncode\npre\nspoiler", additionalAttributes: [
            EditedMessageAttribute(date: 1_700_000_100, isHidden: false), AuthorSignatureMessageAttribute(signature: "Editor"),
            ForwardOptionsMessageAttribute(hideNames: true, hideCaptions: false), ConsumableContentMessageAttribute(consumed: false),
            ReactionsMessageAttribute(canViewList: true, isTags: false, reactions: [], recentPeers: [], topPeers: []),
            RestrictedContentMessageAttribute(rules: []), entities
        ]).message)
        XCTAssertTrue(ChatCompactTextEntry.newsPreviewEligible(newsPost, contentSettings: .default))
        let withEmoji = newsPost.withUpdatedAttributes(newsPost.attributes.filter { !($0 is TextEntitiesMessageAttribute) } + [TextEntitiesMessageAttribute(entities: [.init(range: 20..<26, type: .CustomEmoji(stickerPack: nil, fileId: 1))])])
        XCTAssertFalse(ChatCompactTextEntry.newsPreviewEligible(withEmoji, contentSettings: .default))
        let restricted = newsPost.withUpdatedAttributes(newsPost.attributes + [RestrictedContentMessageAttribute(rules: [.init(platform: "all", reason: "copyright", text: "Unavailable")])])
        XCTAssertFalse(ChatCompactTextEntry.newsPreviewEligible(restricted, contentSettings: .default))
        XCTAssertFalse(ChatCompactTextEntry.newsPreviewEligible(newsPost.withUpdatedText(""), contentSettings: .default))
    }

    func testScrollPositionFallsBackToAlbumEntryAndClampsExtremeTimestamps() {
        let peerId = PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(201))
        let peer = makeChatTestUser(id: peerId, firstName: "Alice")
        let group = MessageGroupInfo(stableId: 50)
        func item(_ id: Int32, _ ts: Int32, grouped: Bool = false) -> ChatHistoryEntry {
            let msg = makeChatTestMessage(stableId: UInt32(id), id: MessageId(peerId: peerId, namespace: Namespaces.Message.Cloud, id: id), groupingKey: grouped ? 50 : nil, groupInfo: grouped ? group : nil, timestamp: ts, flags: [.Incoming], author: peer, text: grouped ? "" : "t", peers: SimpleDictionary([peerId: peer]))
            return .MessageEntry(msg, MessageIndex(msg), true, .bubble, .Full(rank: nil, rankType: .none, header: .normal), nil, .init(nil, .init(chatTheme: theme)))
        }
        let m10 = item(10, 100), p20 = item(20, 200, grouped: true), p22 = item(22, 200, grouped: true), m30 = item(30, 300)
        let album = ChatHistoryEntry.groupedPhotos([p20, p22], groupInfo: group)

        func anchor(_ id: Int32, _ ts: Int32) -> MessageHistoryAnchorIndex {
            .message(MessageIndex(id: MessageId(peerId: peerId, namespace: Namespaces.Message.Cloud, id: id), timestamp: ts))
        }
        let cases: [(MessageHistoryAnchorIndex, [ChatHistoryEntry], TimeInterval, AnyHashable, AnyHashable?)] = [
            (anchor(15, 150), [m10, album, m30], 0, AnyHashable(album.stableId), nil),
            (anchor(21, 200), [m10, album, m30], 0, AnyHashable(album.stableId), nil),
            (.lowerBound, [album, m30], 0, AnyHashable(album.stableId), nil),
            (anchor(20, 200), [m10, album, m30], 0, AnyHashable(album.stableId), AnyHashable(p20.stableId)),
            (anchor(10, Int32.min + 5), [m10, album, m30], 100, AnyHashable(m10.stableId), nil)
        ]
        for (idx, entries, diff, expectedId, expectedInner) in cases {
            let view = ChatHistoryView(originalView: nil, filteredEntries: entries.map { ChatWrappedEntry(appearance: .init(entry: $0, appearance: appAppearance), tag: nil, commentDiscussionGroupId: .unknown) }, theme: theme, locationInput: .init(content: .Initial(count: entries.count, scrollPosition: nil), chatLocation: .peer(peerId), tag: nil, id: 0))
            let pos = ChatHistoryViewScrollPosition.index(index: idx, position: .center(id: 0, innerId: nil, animated: false, focus: .init(focus: false), inset: 0), directionHint: .Down, animated: false)
            guard case let .center(id, innerId, _, _, _) = resolveHistoryScrollPosition(from: nil, to: view, timeDifference: diff, scrollPosition: pos).scrollToItem else { return XCTFail() }
            XCTAssertEqual(id, expectedId)
            if expectedInner != nil || diff == 0 { XCTAssertEqual(innerId, expectedInner) }
        }
    }
}

private func wrapped(_ entry: ChatHistoryEntry, discussion: CachedChannelData.LinkedDiscussionPeerId) -> ChatWrappedEntry {
    ChatWrappedEntry(appearance: AppearanceWrapperEntry(entry: entry, appearance: appAppearance), tag: nil, commentDiscussionGroupId: discussion)
}

extension ChatHistoryMediaModeTests {
    func testCommentCountUpdateKeepsTheBottomBounceInProgress() throws {
        applyMacEnglishStrings()
        let context = try sharedCardAccount()
        let frame = CGRect(x: 0, y: 0, width: 460, height: 400)
        let window = NSWindow(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let model = ChatLoomHistoryModel(frame: frame)
        let host = try XCTUnwrap(ChatLoomHistoryListHost(model: model, context: context, environment: LoomUIEnvironment { LoomUIContext(theme: .light, localize: { $0 }) }, bubbleShape: .direct))
        window.contentView?.addSubview(model.container)
        let view = try XCTUnwrap(host.list.loomView)
        let interaction = ChatInteraction(chatLocation: .peer(channelId), context: context, mode: .history)
        func row(_ id: Int32, comments: Int32 = 5) throws -> ChatCompactTextItem {
            let item = try XCTUnwrap(ChatCompactTextItem(frame.size, entry: makeEntry(id: id, hasThread: true, commentCount: comments), interaction: interaction, presentation: theme, channelCommentButton: true))
            _ = item.makeSize(frame.width)
            return item
        }
        let rows = try (1 ... 12).reversed().map { try row(Int32($0)) }
        model.merge(with: ChatHistoryTransition(deleted: [], inserted: rows.enumerated().map { ($0.offset, $0.element) }, updated: [], state: .down(false)))
        let scroll = try XCTUnwrap(host.list.scrollElement)
        XCTAssertEqual(scroll.scrollOffset.y, scroll.maxScrollOffset, accuracy: 0.5)

        var time = CACurrentMediaTime()
        view.setGlideReplayClock { time }
        defer { view.setGlideReplayClock(nil) }
        func step() { time += 1.0 / 120; view.stepGlideReplay(1.0 / 120) }
        func scrollWheel(_ delta: Int32, phase: CGScrollPhase) throws {
            let event = try XCTUnwrap(CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1, wheel1: delta, wheel2: 0, wheel3: 0))
            event.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1)
            event.setIntegerValueField(.scrollWheelEventScrollPhase, value: Int64(phase.rawValue))
            view.scrollWheel(with: try XCTUnwrap(NSEvent(cgEvent: event)), scrolling: scroll)
            step()
        }
        try scrollWheel(0, phase: .began)
        for _ in 0 ..< 8 { try scrollWheel(-62, phase: .changed) }
        try scrollWheel(0, phase: .ended)
        for _ in 0 ..< 7 { step() }
        let stretch = view.overscroll(of: scroll)
        XCTAssertGreaterThan(stretch, 15)
        XCTAssertTrue(model.liveScrolling)

        let updated = try row(12, comments: 18)
        XCTAssertEqual(updated.height, rows[0].height)
        model.merge(with: ChatHistoryTransition(deleted: [], inserted: [], updated: [(0, updated)]))
        XCTAssertTrue(model.item(at: 0) === updated)
        XCTAssertEqual(view.overscroll(of: scroll), stretch, accuracy: 0.5)
        for _ in 0 ..< 120 { step() }
        XCTAssertEqual(view.overscroll(of: scroll), 0, accuracy: 0.5)
        XCTAssertFalse(model.liveScrolling)
        XCTAssertTrue(model.positionBridge.isPinned)
    }

    func testCommentsFooterRepliersReachTheChromeAvatarImages() throws {
        applyMacEnglishStrings()
        let context = try sharedCardAccount()
        let repliers: [Peer] = (1 ... 3).map { makeChatTestUser(id: PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(Int64(700 + $0))), firstName: "Replier \($0)") }
        let message = try XCTUnwrap(makeEntry(id: 1, hasThread: true, commentCount: 19, repliers: repliers).message)
        let comments = try XCTUnwrap(ChatCompactChrome.comments(message, isLoading: false, presentation: theme))
        XCTAssertEqual(Set(comments.peers.map(\.id)), Set(repliers.map(\.id)))
        var chrome = ChatLoomDrawnRowChrome()
        chrome.account = context.account
        XCTAssertTrue(chrome.addComments(comments.drawn(bubbleMode: true), bubble: CGRect(x: 40, y: 10, width: 320, height: 140), incoming: true))
        let scope = ChatLoomDrawnRows(textOffset: 0)
        let admitted = try XCTUnwrap(chrome.admit(key: 9, prefix: "comments", palette: LoomTheme.light.identity, registry: scope.registry, images: scope.images))
        guard case let .record(value) = admitted.value, case let .record(footer) = value["cmf"] else { return XCTFail() }
        let ids = try XCTUnwrap(footer["av"]?.asList).compactMap(\.asString)
        XCTAssertEqual(ids, comments.peers.reversed().map { String($0.id.toInt64()) })
        var requests: [LoomImageRequest] = []
        for name in ids.map({ "peer:\($0)" }) {
            XCTAssertTrue(scope.images.chrome.handles(name))
            let delivered = expectation(description: name)
            delivered.assertForOverFulfill = false
            if let req = scope.images.chrome.loadImage(name, size: CGSize(width: 22, height: 22), scale: 2, update: { img, _ in if img != nil { delivered.fulfill() } }) { requests.append(req) }
        }
        waitForExpectations(timeout: 10)
        requests.forEach { $0.cancel() }
    }

    func testMidRunSplitCapturesFloatingAvatarMotionGeometryThroughReshapingBeginMotion() throws {
        UITestBootstrap.install()
        let groupId = PeerId(namespace: Namespaces.Peer.CloudChannel, id: ._internalFromInt64Value(7001))
        let alice = makeChatTestUser(id: PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(501)), firstName: "Alice")
        let group = makeChatTestChannel(id: groupId, title: "Group", info: .group(.init(flags: [])))
        let context = try sharedCardAccount()
        let frame = CGRect(x: 0, y: 0, width: 460, height: 500)
        let window = NSWindow(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.orderFrontRegardless()
        defer { window.close() }

        let model = ChatLoomHistoryModel(frame: frame)
        let host = try XCTUnwrap(ChatLoomHistoryListHost(model: model, context: context, environment: LoomUIEnvironment { LoomUIContext(theme: .light, localize: { $0 }) }, bubbleShape: nil))
        window.contentView?.addSubview(model.container)
        host.floatingAvatars.pinnedContainer = model.container
        host.floatingAvatars.isEnabled = true

        let interaction = ChatInteraction(chatLocation: .peer(groupId), context: context, mode: .history)
        func makeRow(_ id: Int32, itemType: ChatItemType) throws -> ChatCompactTextItem {
            let msg = makeChatTestMessage(stableId: UInt32(id), id: MessageId(peerId: group.id, namespace: Namespaces.Message.Cloud, id: id), timestamp: 1_700_000_000 + id * 5, flags: [.Incoming], author: alice, text: "Message \(id)", peers: SimpleDictionary([group.id: group, alice.id: alice]))
            let item = try XCTUnwrap(ChatCompactTextItem(frame.size, entry: .MessageEntry(msg, msg.index, true, .bubble, itemType, nil, .init(nil, .init(chatTheme: theme))), interaction: interaction, presentation: theme, channelCommentButton: false))
            _ = item.makeSize(frame.width)
            return item
        }
        let initial: [HostedRowItem] = try [7, 6, 5, 4, 3, 2, 1].map { (i: Int32) in
            let itemType: ChatItemType = i == 7 ? .Full(rank: nil, rankType: .none, header: .short) : .Short(rank: nil, rankType: .none, header: i == 1 ? .normal : .short)
            return try makeRow(i, itemType: itemType)
        }
        model.merge(with: ChatHistoryTransition(deleted: [], inserted: initial.enumerated().map { ($0.offset, $0.element) }, updated: [], state: .down(false)))
        XCTAssertEqual(host.floatingAvatars.avatarCount, 1)

        let deletedHeight = initial[3].height
        let updatedRow4 = try makeRow(3, itemType: .Full(rank: nil, rankType: .none, header: .short))
        let splitItems: [HostedRowItem] = [initial[0], initial[1], initial[2], updatedRow4, initial[5], initial[6]]
        host.surfaceBeginMotion(initial, range: NSRange(location: 0, length: initial.count), removing: [initial[3].stableId], reshaping: [updatedRow4.stableId])
        host.surfacePresent(splitItems, animated: false, hold: nil, inserted: [], morphing: [])
        host.surfaceEndMotion(ChatLoomHistoryMotion(slides: true, fadeOut: [initial[3].stableId]), items: splitItems, range: NSRange(location: 0, length: splitItems.count))
        XCTAssertEqual(host.floatingAvatars.avatarCount, 2)
        XCTAssertTrue(host.floatingAvatars.avatarLayers.contains { layer in
            (layer.animationKeys() ?? []).contains { key in
                key.hasPrefix("floatingAvatar.") && ((layer.animation(forKey: key) as? CAKeyframeAnimation)?.values?.first as? NSValue).map { abs(abs($0.pointValue.y) - deletedHeight) < 2 } == true
            }
        })
    }

    func testPreparationFilteringSummarizeAnchorAndCompactClassification() {
        let baseEntries = (1 ... 6).map { wrapped(makeEntry(id: Int32($0), hasThread: false, text: "Msg \($0)"), discussion: .known(nil)) }
        let e2Edited = wrapped(makeEntry(id: 2, hasThread: true, commentCount: 3, text: "Msg 2"), discussion: .known(discussionId))
        let location = ChatHistoryLocationInput(content: .Initial(count: 10, scrollPosition: nil), chatLocation: .peer(channelId), tag: nil, id: 0)
        let baseView = ChatHistoryView(originalView: nil, filteredEntries: Array(baseEntries.prefix(3)), theme: theme, locationInput: location)
        XCTAssertNil(changedHistoryEntriesForPreparation(from: nil, to: baseView))
        XCTAssertEqual(changedHistoryEntriesForPreparation(from: baseView, to: ChatHistoryView(originalView: nil, filteredEntries: [baseEntries[0], e2Edited, baseEntries[2]], theme: theme, locationInput: location, patch: (baseView, [0, 1])))?.map(\.stableId), [e2Edited.stableId])
        XCTAssertEqual(changedHistoryEntriesForPreparation(from: baseView, to: ChatHistoryView(originalView: nil, filteredEntries: Array(baseEntries.prefix(4)), theme: theme, locationInput: location, tail: (baseView, 3)))?.map(\.stableId), [baseEntries[3].stableId])
        XCTAssertNil(changedHistoryEntriesForPreparation(from: baseView, to: ChatHistoryView(originalView: nil, filteredEntries: [baseEntries[0], e2Edited, baseEntries[2]], theme: theme, locationInput: location)))

        var editedOnly = baseEntries
        editedOnly[3] = wrapped(makeEntry(id: 4, hasThread: false, text: "Edited 4"), discussion: .known(nil))
        XCTAssertNil(findSummarizeScrollAnchor(from: baseEntries, to: editedOnly, updatedRows: [baseEntries.count - 1 - 3]))
        func summarize(_ idx: Int) -> ChatWrappedEntry {
            let e = baseEntries[idx].entry
            return wrapped(.MessageEntry(e.message!, e.index, true, .bubble, .Full(rank: nil, rankType: .none, header: .normal), nil, .init(nil, .init(summarize: .loading(toLang: nil)))), discussion: .known(nil))
        }
        var multiSum = baseEntries; multiSum[1] = summarize(1); multiSum[4] = summarize(4)
        XCTAssertEqual(findSummarizeScrollAnchor(from: baseEntries, to: multiSum, updatedRows: [baseEntries.count - 1 - 4, baseEntries.count - 1 - 1]), multiSum[1].stableId)
        var reordered = baseEntries; reordered.swapAt(1, 4); reordered[4] = summarize(1)
        XCTAssertEqual(findSummarizeScrollAnchor(from: baseEntries, to: reordered, updatedRows: [baseEntries.count - 1 - 4]), reordered[4].stableId)

        let photo = TelegramMediaImage(imageId: MediaId(namespace: Namespaces.Media.CloudImage, id: 10), representations: [TelegramMediaImageRepresentation(dimensions: PixelDimensions(width: 800, height: 600), resource: LocalFileMediaResource(fileId: 10), progressiveSizes: [], immediateThumbnailData: nil, hasVideo: false, isPersonal: false)], immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: [])
        let doc = makeChatTestMediaFile(fileId: MediaId(namespace: Namespaces.Media.CloudFile, id: 11), resource: LocalFileMediaResource(fileId: 11), mimeType: "application/pdf", size: 4096, attributes: [.FileName(fileName: "report.pdf")])
        let video = makeChatTestMediaFile(fileId: MediaId(namespace: Namespaces.Media.CloudFile, id: 12), resource: LocalFileMediaResource(fileId: 12), mimeType: "video/mp4", size: 8192, attributes: [.Video(duration: 10, size: PixelDimensions(width: 640, height: 360), flags: [], preloadSize: nil, coverTime: nil, videoCodec: nil), .FileName(fileName: "clip.mp4")])
        let entries: [ChatWrappedEntry] = [
            wrapped(makeEntry(id: 1, hasThread: false, text: "Plain text"), discussion: .known(nil)),
            wrapped(.DateEntry(MessageIndex(id: MessageId(peerId: channelId, namespace: 0, id: 2), timestamp: 1_700_000_002), .bubble, theme, .init()), discussion: .known(nil)),
            wrapped(makeEntry(id: 3, hasThread: false, text: "Photo", media: [photo]), discussion: .known(nil)),
            wrapped(makeEntry(id: 4, hasThread: false, text: "", media: [doc]), discussion: .known(nil)),
            wrapped(makeEntry(id: 5, hasThread: false, text: "", media: [video]), discussion: .known(nil)),
            wrapped(makeEntry(id: 6, hasThread: false, text: "", media: [TelegramMediaAction(action: .titleUpdated(title: "Renamed"))]), discussion: .known(nil)),
            wrapped(.groupedPhotos([makeEntry(id: 7, hasThread: false, text: "", media: [photo]), makeEntry(id: 8, hasThread: false, text: "", media: [photo])], groupInfo: MessageGroupInfo(stableId: 500)), discussion: .known(nil)),
            wrapped(.UnreadEntry(MessageIndex(id: MessageId(peerId: channelId, namespace: 0, id: 9), timestamp: 1_700_000_009), .bubble, theme, .init()), discussion: .known(nil))
        ]
        for onMain in [false, true] {
            for compact in [false, true] {
                let actual = classifyCompactEntriesForPreparation(entries[...], measuresOnMain: onMain, preparesCompactForMain: compact)
                XCTAssertEqual(actual.separators.map(\.stableId), onMain ? entries.filter { ChatLoomHistorySeparatorItem.Kind(entry: $0.entry) != nil }.map(\.stableId) : [])
                XCTAssertEqual(actual.services.map(\.stableId), compact ? entries.filter { (onMain || $0.entry.isFakeMessage) && ChatLoomHistoryServiceItem.handles($0.entry) }.map(\.stableId) : [])
                XCTAssertEqual(actual.attachments.map(\.stableId), compact ? entries.filter { ChatCompactAttachmentItem.isAttachmentEntry($0.entry) }.map(\.stableId) : [])
                XCTAssertEqual(actual.media.map(\.stableId), compact ? entries.filter { ChatCompactMediaItem.isMediaEntry($0.entry) }.map(\.stableId) : [])
            }
        }
    }
}

private func makeEntry(id: Int32, hasThread: Bool, commentCount: Int32 = 0, repliers: [Peer] = [], text: String = "First paragraph.\n\nLast paragraph.", additionalAttributes: [MessageAttribute] = [], media: [Media] = []) -> ChatHistoryEntry {
    let channel = makeChatTestChannel(id: channelId, title: "Channel", info: .broadcast(TelegramChannelBroadcastInfo(flags: [.hasDiscussionGroup])))
    var attributes: [MessageAttribute] = [ViewCountMessageAttribute(count: 101)]
    if hasThread { attributes.append(ReplyThreadMessageAttribute(count: commentCount, latestUsers: repliers.map(\.id), commentsPeerId: discussionId, maxMessageId: nil, maxReadMessageId: nil)) }
    var peers = SimpleDictionary<PeerId, Peer>([channelId: channel])
    for replier in repliers { peers[replier.id] = replier }
    let message = makeChatTestMessage(stableId: UInt32(id), id: MessageId(peerId: channelId, namespace: Namespaces.Message.Cloud, id: id), timestamp: 1_700_000_000 + id, flags: [.Incoming], author: channel, text: text, attributes: attributes + additionalAttributes, media: media, peers: peers)
    return .MessageEntry(message, message.index, true, .bubble, .Full(rank: nil, rankType: .none, header: .normal), nil, .init())
}
