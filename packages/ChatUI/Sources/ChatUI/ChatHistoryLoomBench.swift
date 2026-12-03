#if DEBUG || LOOM_BENCH
import Cocoa
import HostedRows
import TGUIKit
import Postbox
import TelegramCore
import SwiftSignalKit
import TelegramContext
import TelegramTheme
import ChatHistoryModel
import LoomUI
import InputDataUI

public final class ChatHistoryLoomBench {
    public let view: NSView
    private var listItems: [HostedRowItem] = []
    private let interaction: ChatInteraction
    private let context: any AccountContextProtocol
    private var list: ChatLoomHistoryList?
    private var host: ChatLoomHistoryListHost?
    private var messages: [Message]
    private let peer: Peer
    private let other: Peer
    private let width: CGFloat
    private let topicFixture: Bool
    private let pagination: Pagination?
    private var page: [HostedRowItem] = []
    private var settledPage: [HostedRowItem] = []

    private final class SizedRow: HostedRowItem {
        override var height: CGFloat { initialSize.height }
    }

    public enum Pagination: String, CaseIterable {
        case fast
        case insert
        case settle
        case trim
        case edge
        case handoff
    }

    public enum Mode: String {
        case list
        case host
    }

    public let mode: Mode

    private typealias SelfCounts = @convention(c) (Int32, UnsafeMutableRawPointer, Int) -> Int32
    private static let selfCounts: SelfCounts? = dlopen(nil, RTLD_NOW).flatMap { dlsym($0, "thread_selfcounts") }.map { unsafeBitCast($0, to: SelfCounts.self) }
    public static var phases: [String: Double] = [:]
    private static var last: Double = 0

    private static func instructions() -> Double {
        guard let f = selfCounts else { return 0 }
        var buf: (UInt64, UInt64) = (0, 0)
        let r = withUnsafeMutableBytes(of: &buf) { f(1, $0.baseAddress!, 16) }
        return r == 0 ? Double(buf.0) / 1e6 : 0
    }

    private static func phase(_ name: String?) {
        let now = instructions()
        if let name { phases[name, default: 0] += now - last }
        last = now
    }

    public init?(context: any AccountContextProtocol, environment: LoomUIEnvironment, mode: Mode, peer: Peer, other: Peer, count: Int, size: NSSize, topicFixture: Bool = false, pagination: Pagination? = nil) {
        self.mode = mode
        self.context = context
        self.peer = peer
        self.other = other
        self.width = size.width
        self.topicFixture = topicFixture
        self.pagination = pagination
        self.interaction = ChatInteraction(chatLocation: .peer(peer.id), context: context, mode: count == 0 ? .scheduled : .history)
        ChatHistoryLoomBench.phase(nil)
        self.view = NSView(frame: size.bounds)
        self.messages = (0 ..< count).map { ChatHistoryLoomBench.message(Int32($0 + 1), peer: peer, other: other, me: context.peerId) }
        switch mode {
        case .list:
            guard let list = ChatLoomHistoryList(context: context, environment: environment, frame: size.bounds) else { return nil }
            self.list = list
            list.view.frame = size.bounds
            list.view.autoresizingMask = [.width, .height]
            view.addSubview(list.view)
        case .host:
            let model = ChatLoomHistoryModel()
            model.container.frame = size.bounds
            model.container.autoresizingMask = [.width, .height]
            view.addSubview(model.container)
            guard let host = ChatLoomHistoryListHost(model: model, context: context, environment: environment, bubbleShape: pagination == nil ? nil : .direct) else { return nil }
            self.host = host
        }
        ChatHistoryLoomBench.phase("setup")
        if count == 0 {
            view.wantsLayer = true
            view.layer?.backgroundColor = theme.chatBackground.cgColor
            if let host, let text = ChatEmptyPeerItem.compactText(chatInteraction: interaction, presentation: theme) {
                host.model.emptyItem = ChatLoomHistoryEmptyPeerItem(size, text: text, interaction: interaction, presentation: theme)
                host.model.historyUpdateEmpties(animated: false)
            }
            return
        }
        let items: [HostedRowItem]
        if let pagination, let host {
            guard host.model.positionEngine != nil else { return nil }
            let pageCount = pagination == .trim ? 5 : pagination == .edge ? 95 : 87
            let older = Array(messages.prefix(pageCount))
            var initial = makeItems(Array(messages.dropFirst(pageCount)))
            let existing = Set(initial.map(\.stableId))
            let finalPage = Array(makeItems(older).filter { !existing.contains($0.stableId) }.prefix(pageCount))
            guard finalPage.count == pageCount, !initial.isEmpty else { return nil }
            if pagination == .trim {
                guard initial.count >= 131 else { return nil }
                for i in 0..<131 {
                    let count = i < 66 ? 66 : 65
                    let total = i < 66 ? 8041 : 9485
                    let index = i < 66 ? i : i - 66
                    let height = total / count + (index < total % count ? 1 : 0)
                    initial[i] = SizedRow(NSMakeSize(width, CGFloat(height)), stableId: initial[i].stableId)
                }
            }
            items = initial
            if pagination == .settle {
                let nearEdge = older.suffix(12).map(\.id)
                let delayed = older.dropLast(12).map { $0.withUpdatedText("Loading").withUpdatedAttributes([]) }
                let pageKeys = Set(finalPage.map(\.stableId))
                page = makeItems(delayed + older.suffix(12)).filter { pageKeys.contains($0.stableId) }
                guard page.count == pageCount else { return nil }
                settledPage = finalPage.filter { item in
                    guard let message = (item as? ChatHistoryMessageRow)?.message else { return false }
                    return !nearEdge.contains(message.id)
                }
            } else if pagination == .trim {
                page = zip(finalPage, [48, 48, 48, 49, 188]).map {
                    SizedRow(NSMakeSize(width, CGFloat($1)), stableId: $0.stableId)
                }
            } else {
                page = finalPage
            }
            host.model.positionWindow = ChatHistoryPositionWindow(containsOldest: false, containsNewest: true)
        } else {
            items = makeItems(messages)
        }
        if ProcessInfo.processInfo.environment["SCREENLAB_ITEM_CLASSES"] != nil {
            print("items " + ChatHistoryLoomBench.itemClasses.sorted { $0.value > $1.value }.map { "\($0.key)=\($0.value)" }.joined(separator: " "))
        }
        ChatHistoryLoomBench.phase("items")
        if let host {
            ChatHistoryLoomBench.phase("insert")
            defer { ChatHistoryLoomBench.phase("populate") }
            host.model.merge(with: ChatHistoryTransition(deleted: [], inserted: items.enumerated().map { ($0.offset, $0.element) }, updated: [], animated: false, state: .down(false)))
            return
        }
        guard let list else { return nil }
        listItems = items
        ChatHistoryLoomBench.phase("insert")
        defer { ChatHistoryLoomBench.phase("populate") }
        list.set(newestFirst: listItems, animated: false)
        list.scrollToBottom(animated: false)
    }

    public static var itemClasses: [String: Int] = [:]

    private func offMainService(_ size: NSSize, entry: ChatHistoryEntry) -> ChatLoomHistoryServiceItem? {
        let interaction = self.interaction
        return DispatchQueue.global(qos: .userInitiated).sync {
            ChatLoomHistoryServiceItem.make(size, entry: entry, interaction: interaction, presentation: theme, channelCommentButton: nil)
        }
    }

    private func makeItems(_ messages: [Message]) -> [HostedRowItem] {
        var entries = messageEntries(messages.map { MessageHistoryEntry(message: $0, isRead: true, location: nil, monthLocation: nil, attributes: MutableMessageHistoryEntryAttributes(authorIsContact: true)) }, location: .peer(peer.id), dayGrouping: true, renderType: theme.bubbled ? .bubble : .list, includeBottom: false, groupingPhotos: true, chatTheme: theme, accountPeerId: context.peerId)
        if topicFixture, let latest = messages.last {
            let position = max(0, entries.count - 5)
            let data = ChatHistoryEntryData(nil, .init(monoforumState: .horizontal))
            let info = Message.AssociatedThreadInfo(title: "Fixture Topic", icon: 1, iconColor: 0, isClosed: false)
            entries.insert(.topicSeparator(MessageIndex(latest), .topic(1, info), theme.bubbled ? .bubble : .list, data), at: position)
        }
        let size = NSMakeSize(width, 800)
        let separators = mode == .host ? ChatLoomHistorySeparatorItem.makeForLab(size, entries: entries, interaction: interaction, presentation: theme) : [:]
        let compactMode = mode == .host ? ProcessInfo.processInfo.environment["SCREENLAB_COMPACT"] : nil
        let compact = compactMode != nil || pagination != nil
        let appChain = compactMode == "app" || pagination != nil
        let items: [HostedRowItem] = entries.reversed().map { entry in
            let item: HostedRowItem = (appChain ? ChatCompactStickerItem.make(size, entry: entry, interaction: interaction, presentation: theme) as HostedRowItem? : nil)
                ?? (separators[entry.stableId] as HostedRowItem?)
                ?? (appChain && entry.message?.media.first is TelegramMediaAction ? offMainService(size, entry: entry) as HostedRowItem? : nil)
                ?? (compact ? ChatCompactTextItem(size, entry: entry, interaction: interaction, presentation: theme, channelCommentButton: nil) as HostedRowItem? : nil)
                ?? (appChain ? ChatCompactCardItem.make(size, entry: entry, interaction: interaction, presentation: theme, channelCommentButton: nil) as HostedRowItem? : nil)
                ?? HostedRowItem(size, stableId: entry.stableId)
            if ProcessInfo.processInfo.environment["SCREENLAB_ITEM_CLASSES"] != nil {
                ChatHistoryLoomBench.itemClasses[String(describing: type(of: item)), default: 0] += 1
            }
            _ = item.makeSize(width)
            return item
        }
        if ProcessInfo.processInfo.environment["SCREENLAB_COMPACT_CHECK"] != nil {
            print("compact-check skipped: \("legacy ChatRowItem rows are not in this build")")
        }
        return items
    }

    public func append() {
        let id = Int32(messages.count + 1)
        let message = ChatHistoryLoomBench.message(id, peer: peer, other: other, me: context.peerId)
        messages.append(message)
        let items = makeItems(Array(messages.suffix(2)))
        guard let item = items.first else { return }
        let transition = ChatHistoryTransition(deleted: [], inserted: [(0, item)], updated: [], animated: true, state: .none(nil), grouping: true)
        if let host {
            host.model.merge(with: transition)
            return
        }
        listItems.insert(item, at: 0)
        list?.set(newestFirst: listItems, animated: true)
    }

    public var paginationView: LoomView? { host?.list.loomView }

    public func applyOlderPage() -> Bool {
        guard let pagination, let host, !page.isEmpty else { return false }
        let count = host.model.count
        let deleted = pagination == .trim ? Array(0..<66) : [count - 1]
        host.model.positionWindow = ChatHistoryPositionWindow(containsOldest: true, containsNewest: pagination != .trim)
        host.model.merge(with: ChatHistoryTransition(deleted: deleted,
            inserted: page.enumerated().map { (count - deleted.count + $0.offset, $0.element) },
            updated: [], animated: false, state: .saveVisible(.upper, false)))
        page.removeAll()
        return true
    }

    public func settleOlderPage() -> Bool {
        guard pagination == .settle, let host, page.isEmpty else { return false }
        let updated = settledPage.compactMap { item in host.model.item(stableId: item.stableId).map { ($0.index, item) } }
        guard !updated.isEmpty else { return false }
        host.model.merge(with: ChatHistoryTransition(deleted: [], inserted: [], updated: updated, animated: false, state: .saveVisible(.upper, false)))
        return true
    }

    public func trimNewerPage() -> Bool {
        guard pagination == .trim, let model = host?.model, model.count > 66 else { return false }
        model.merge(with: ChatHistoryTransition(deleted: Array(0..<65) + [model.count - 1], inserted: [],
            updated: [], animated: false, state: .saveVisible(.upper, false)))
        return true
    }

    public func paginationHasRows(at offset: CGFloat) -> Bool {
        guard let view = paginationView, let scroll = view.firstScroll(),
              let content = view.scrollContentLayers(of: scroll).first else { return false }
        let viewport = CGRect(x: 0, y: offset, width: scroll.frame.width, height: scroll.frame.height)
        func draws(_ layer: CALayer) -> Bool {
            guard !layer.isHidden, layer.opacity > 0 else { return false }
            return layer.contents != nil || (layer.backgroundColor?.alpha ?? 0) > 0
                || (layer as? CAShapeLayer)?.path != nil || layer.sublayers?.contains(where: draws) == true
        }
        for fe in view.runtime.lazyForEaches {
            for row in fe.children {
                for layer in ChatLoomHistoryRowMotion.renderLayers(in: row)
                    where layer.convert(layer.bounds, to: content).intersects(viewport) && draws(layer) {
                    return true
                }
            }
        }
        return false
    }

    public var traceLine: String {
        if let host {
            return "offset \(host.model.clipBounds.minY) doc \(host.model.documentSize.height)"
        }
        return "-"
    }

    public func scroll(by dy: CGFloat) {
        if let host {
            host.list.scroll(by: -dy)
            return
        }
        list?.scroll(by: -dy)
    }

    public static func user(_ id: Int64, _ first: String, _ last: String) -> TelegramUser {
        TelegramUser(id: PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value(id)), accessHash: nil, firstName: first, lastName: last, username: nil, phone: nil, photo: [], botInfo: nil, restrictionInfo: nil, flags: [], emojiStatus: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil)
    }

    static func text(_ i: Int32) -> String {
        switch i % 9 {
        case 0: return "Short \(i)"
        case 1: return "Message \(i): a longer line of text that wraps onto a second line inside the bubble so the height differs from its neighbours."
        case 2: return "👍"
        case 3: return "Line one of \(i)\nLine two\nLine three"
        case 4: return "Link https://telegram.org in message \(i)"
        case 5: return "Reply \(i)"
        case 6: return "Forwarded \(i)"
        case 7: return "Outgoing \(i) with a few more words"
        default: return "Text \(i)"
        }
    }

    static func message(_ i: Int32, peer: Peer, other: Peer, me: PeerId) -> Message {
        let base: Int32 = 1_700_000_000
        let outgoing = i % 3 == 0 || i % 9 == 7
        var attributes: [MessageAttribute] = []
        var forwardInfo: MessageForwardInfo?
        var media: [Media] = []
        var text = text(i)
        var peers = SimpleDictionary<PeerId, Peer>()
        peers[peer.id] = peer
        peers[other.id] = other
        var associated = SimpleDictionary<MessageId, Message>()
        if i % 9 == 5, i > 1 {
            let replyId = MessageId(peerId: peer.id, namespace: Namespaces.Message.Cloud, id: i - 1)
            attributes.append(ReplyMessageAttribute(messageId: replyId, threadMessageId: nil, quote: nil, isQuote: false, innerSubject: nil))
            associated[replyId] = Message(stableId: UInt32(i - 1), stableVersion: 0, id: replyId, globallyUniqueId: nil, groupingKey: nil, groupInfo: nil, threadId: nil, timestamp: base + (i - 1) * 3 * 3600, flags: [.Incoming], tags: [], globalTags: [], localTags: [], customTags: [], forwardInfo: nil, author: peer, text: ChatHistoryLoomBench.text(i - 1), attributes: [], media: [], peers: peers, associatedMessages: SimpleDictionary(), associatedMessageIds: [], associatedMedia: [:], associatedThreadInfo: nil, associatedStories: [:])
        }
        if i % 9 == 6 {
            forwardInfo = MessageForwardInfo(author: other, source: nil, sourceMessageId: nil, date: base, authorSignature: nil, psaType: nil, flags: [])
        }
        if i % 9 == 4 {
            let range = (text as NSString).range(of: "https://telegram.org")
            attributes.append(TextEntitiesMessageAttribute(entities: [MessageTextEntity(range: range.location ..< range.location + range.length, type: .Url)]))
        }
        if i % 11 == 0 {
            attributes.append(ReactionsMessageAttribute(canViewList: false, isTags: false, reactions: [MessageReaction(value: .builtin("👍"), count: 3, chosenOrder: nil)], recentPeers: [], topPeers: []))
        }
        if i % 17 == 0 {
            media = [TelegramMediaAction(action: .historyScreenshot)]
            text = ""
        }
        let author: Peer? = outgoing ? nil : peer
        return Message(stableId: UInt32(i), stableVersion: 0, id: MessageId(peerId: peer.id, namespace: Namespaces.Message.Cloud, id: i), globallyUniqueId: nil, groupingKey: nil, groupInfo: nil, threadId: nil, timestamp: base + i * 3 * 3600, flags: outgoing ? [] : [.Incoming], tags: [], globalTags: [], localTags: [], customTags: [], forwardInfo: forwardInfo, author: author ?? TelegramUser(id: me, accessHash: nil, firstName: "Lab", lastName: "User", username: nil, phone: nil, photo: [], botInfo: nil, restrictionInfo: nil, flags: [], emojiStatus: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil), text: text, attributes: attributes, media: media, peers: peers, associatedMessages: associated, associatedMessageIds: [], associatedMedia: [:], associatedThreadInfo: nil, associatedStories: [:])
    }
}
#endif
