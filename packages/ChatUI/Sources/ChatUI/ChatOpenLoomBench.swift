#if LOOM_BENCH
import AppKit
import ChatHistoryModel
import LoomUI
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramTheme
import TGUIKit

public final class ChatOpenLoomBench {
    public let view: ChatControllerView
    private let interaction: ChatInteraction
    private let pinnedMessage: Message
    private let preparation = MetaDisposable()
    public private(set) var historyComplete = false

    public static func withDrawnChat<Result>(_ body: () -> Result) -> Result {
        let usesDrawnHistory = ChatLoomHistoryListHost.usesDrawnHistoryInBenchmark
        let screenOverride = ChatScreenLoom.screenOverride
        ChatLoomHistoryListHost.usesDrawnHistoryInBenchmark = true
        ChatScreenLoom.screenOverride = true
        defer {
            ChatLoomHistoryListHost.usesDrawnHistoryInBenchmark = usesDrawnHistory
            ChatScreenLoom.screenOverride = screenOverride
        }
        return body()
    }

    public static func messages(count: Int, peer: Peer, forwardSource: Peer, accountPeerId: PeerId) -> [Message] {
        let attachments = ProcessInfo.processInfo.environment["SCREENLAB_ATTACHMENT_CORPUS"] != nil
        let broadcast: Bool
        if let channel = peer as? TelegramChannel, case .broadcast = channel.info { broadcast = true } else { broadcast = false }
        let me = ChatBubbleLoomBench.user(accountPeerId.id._internalGetInt64Value(), "Lab", "User")
        return (1 ... count).map { index in
            let id = Int32(index)
            let sample = ChatHistoryLoomBench.message(id, peer: peer, other: forwardSource, me: accountPeerId)
            if ChatCompactListBench.mixed {
                return ChatCompactListBench.message(id, chat: peer, me: me, members: [], albums: false)
            }
            if ChatCompactReplyBench.enabled, let author = sample.author {
                return ChatCompactReplyBench.message(id, chat: peer, author: author, incoming: sample.flags.contains(.Incoming),
                                                     peers: sample.peers, attributes: [])
            }
            let sticker = ChatCompactStickerBench.payload(id)
            let family: ChatBubbleCorpus.Family = index.isMultiple(of: 2) ? .file : .voice
            guard let media = sticker?.1 ?? ChatCompactMediaBench.media(id) ?? (attachments ? ChatBubbleCorpus.audioMedia(id, family: family) : nil),
                  sticker != nil || !media.isEmpty else { return sample }
            let groupingKey = sticker == nil && ChatCompactMediaBench.corpus != "group-mixed" ? ChatCompactMediaBench.groupingKey(id) : nil
            let outgoing = !broadcast && (groupingKey.map { $0.isMultiple(of: 2) } ?? ChatBubbleCorpus.isOutgoing(id))
            var peers = sample.peers
            peers[me.id] = me
            peers[forwardSource.id] = forwardSource
            let author: Peer? = outgoing ? me : (peer is TelegramUser || broadcast ? peer : forwardSource)
            var attributes = sticker == nil ? [] : ChatCompactStickerBench.attributes(id)
            if broadcast {
                attributes.append(ViewCountMessageAttribute(count: Int(id) + 150))
                if id % 3 == 0 { attributes.append(AuthorSignatureMessageAttribute(signature: "Lab Editor")) }
            }
            return Message(stableId: sample.stableId, stableVersion: 0, id: sample.id, globallyUniqueId: nil,
                           groupingKey: groupingKey, groupInfo: groupingKey.map { MessageGroupInfo(stableId: UInt32(truncatingIfNeeded: $0)) },
                           threadId: nil, timestamp: sample.timestamp, flags: outgoing ? [] : [.Incoming],
                           tags: [], globalTags: [], localTags: [], customTags: [], forwardInfo: nil, author: author, text: sticker?.0 ?? ChatCompactMediaBench.text(id), attributes: attributes,
                           media: media, peers: peers, associatedMessages: SimpleDictionary(), associatedMessageIds: [],
                           associatedMedia: [:], associatedThreadInfo: nil, associatedStories: [:])
        }
    }

    public static func prepareMedia(context: any AccountContextProtocol, histories: [[Message]] = []) {
        if ChatCompactListBench.mixed {
            ChatLoomDrawnVisualCorpus.store(histories.flatMap { $0.flatMap(\.media) }, mediaBox: context.account.postbox.mediaBox)
            return
        }
        if ChatCompactReplyBench.enabled {
            ChatCompactReplyBench.store(mediaBox: context.account.postbox.mediaBox)
        }
        ChatCompactStickerBench.store(mediaBox: context.account.postbox.mediaBox)
        guard ChatCompactMediaBench.corpus != nil else { return }
        ChatLoomDrawnVisualCorpus.store((1 ... Int32(ChatCompactMediaBench.corpus == "group-mixed" ? 120 : 48)).flatMap { ChatCompactMediaBench.media($0) ?? [] }, mediaBox: context.account.postbox.mediaBox)
    }

    public static func benchmarkPendingPhoto(_ id: Int32) -> TelegramMediaImage {
        ChatLoomDrawnVisualCorpus.photo(id, family: .photo, slot: 7)
    }

    public static func benchmarkPhotos(_ ids: [Int32], mediaBox: MediaBox) -> [Int32: TelegramMediaImage] {
        let photos = ids.map { ($0, ChatLoomDrawnVisualCorpus.photo($0, family: .photo)) }
        ChatLoomDrawnVisualCorpus.store(photos.map(\.1), mediaBox: mediaBox)
        return Dictionary(uniqueKeysWithValues: photos)
    }

    public init?(context: any AccountContextProtocol, peer: Peer, peerView: PeerView, messages: [Message], frame: NSRect, pinned: Bool = true) {
        guard let pinnedMessage = messages.first else { return nil }
        let location = ChatLocation.peer(peer.id)
        let interaction = ChatInteraction(chatLocation: location, context: context)
        self.interaction = interaction
        self.pinnedMessage = pinnedMessage
        view = ChatControllerView(frame: frame, chatInteraction: interaction)
        guard view.screenHost != nil, view.loomHistoryList?.list.drawnRows != nil,
              view.bubblesView.headerDocument != nil, view.inputView.document != nil else { return nil }

        let count = messages.count
        let presentation = theme
        let entries = messageEntries(
            messages.map { MessageHistoryEntry(message: $0, isRead: true, location: nil, monthLocation: nil, attributes: MutableMessageHistoryEntryAttributes(authorIsContact: true)) },
            location: location, dayGrouping: true, renderType: presentation.bubbled ? .bubble : .list, includeBottom: false,
            groupingPhotos: true, autoplayMedia: ChatCompactListBench.mixed ? ChatCompactListBench.autoplay : nil,
            chatTheme: presentation, accountPeerId: context.peerId
        )
        let appearance = appAppearance
        let history = ChatHistoryView(originalView: nil, filteredEntries: entries.map { ChatWrappedEntry(appearance: .init(entry: $0, appearance: appearance), tag: nil) },
                                      theme: presentation, locationInput: .init(content: .Initial(count: count, scrollPosition: nil), chatLocation: location, tag: nil, id: 0))
        interaction.update(animated: false) {
            $0.updatedPeer { _ in peer }.updatedMainPeer(peer)
                .withUpdatedPinnedMessageId(pinned ? .init(messageId: pinnedMessage.id, message: pinnedMessage, isLatest: true) : nil)
                .updatedHistoryCount(count)
        }
        view.bubblesView.batchHeaderDocument {
            view.bubblesView.update(peerView, story: nil, counters: .init(), animated: false)
            view.chatTheme = presentation
            view.updateHeader(interaction.presentation, false)
        }
        view.updateBackground(presentation.controllerBackgroundMode, navigationView: nil, isStandalone: false)
        view.inputView.updateInterface(with: interaction)
        view.updateFrame(frame, transition: .immediate)

        preparation.set((prepareEntries(from: nil, to: history, timeDifference: context.timeDifference,
                                        initialSize: view.history.frame.size, interaction: interaction, animated: false,
                                        scrollPosition: .scroll(.down(false)), reason: .Initial(fadeIn: false),
                                        animationInterface: nil, side: nil, messagesViewQueue: Queue(name: "chat-open-benchmark"),
                                        preparesOpeningText: true)
                         |> deliverOnMainQueue).start(next: { [weak self] transition, opening in
            guard let self else { return }
            if let opening {
                self.view.mergeOpeningHistory(transition, position: opening, appearAnimated: false)
            } else {
                self.view.history.merge(with: transition)
            }
        }, completed: { [weak self] in
            self?.historyComplete = true
        }))
    }

    deinit {
        preparation.dispose()
    }

    public func scrollHistory(by dy: CGFloat) -> Bool {
        if let list = view.loomHistoryList?.list, let scroll = list.scrollElement {
            let before = scroll.scrollOffset.y
            list.scroll(by: -dy)
            return scroll.scrollOffset.y != before
        }
        let history = view.history
        let before = history.presentedClipBounds.minY
        history.setClipOrigin(NSMakePoint(0, before + dy), cancel: false)
        return history.presentedClipBounds.minY != before
    }

    public var realizedHistoryRows: String {
        guard let root = view.loomHistoryList?.list.loomView, let list = root.runtime.lazyForEaches.first, let rows = list.lazyRows else { return "none" }
        return "realized=\(rows.filter { $0 != nil }.count) total=\(rows.count) children=\(list.children.count) span=\(String(describing: list.realizedSpan))"
    }

    public var firstViewportReady: Bool {
        view.benchmarkFirstViewportReady
    }

    public func setHeaderAccessories(pinned: Bool, translate: Bool, animated: Bool) {
        let message = pinnedMessage
        interaction.update(animated: animated) {
            $0.withUpdatedPinnedMessageId(pinned ? .init(messageId: message.id, message: message, isLatest: true) : nil)
                .withUpdatedTranslateState(translate ? .init(canTranslate: true, translate: false, to: "en", paywall: false, result: [:]) : nil)
        }
        view.bubblesView.updatePresentation(interaction.presentation, force: true)
        view.updateHeader(interaction.presentation, animated)
    }

    public func setSearch(_ inSearch: Bool, peer: Peer? = nil, animated: Bool) {
        interaction.update(animated: animated) {
            $0.updatedSearchMode(ChatSearchModeState(inSearch: inSearch, peer: peer.map { EnginePeer($0) }))
        }
        view.bubblesView.updatePresentation(interaction.presentation, force: true)
        view.updateHeader(interaction.presentation, animated)
    }

    public func searchFrom() {
        view.header.searchController?.searchView.initToken()
    }

    public var searchInset: CGFloat {
        view.header.searchController?.searchView.placeholderTextInset ?? -1
    }

    public var headerMotions: [String] {
        guard let root = view.bubblesView.headerDocument?.layer else { return [] }
        var motions: [String] = []
        func describe(_ animation: CAAnimation) -> String {
            if let group = animation as? CAAnimationGroup {
                return "group[" + (group.animations ?? []).map(describe).joined(separator: ", ") + "]"
            }
            let path = (animation as? CAPropertyAnimation)?.keyPath ?? "-"
            if let basic = animation as? CABasicAnimation {
                return "\(path) \(String(describing: basic.fromValue ?? "nil")) -> \(String(describing: basic.toValue ?? "nil")) \(basic.duration)s"
            }
            return "\(path) \(type(of: animation)) \(animation.duration)s"
        }
        func visit(_ layer: CALayer, path: String) {
            let name = path + "/" + String(describing: type(of: layer)) + (layer.name.map { "(\($0))" } ?? "")
            for key in layer.animationKeys() ?? [] {
                guard let animation = layer.animation(forKey: key) else { continue }
                motions.append("\(name) frame=\(layer.frame) [\(key)] \(describe(animation))")
            }
            for sublayer in layer.sublayers ?? [] {
                visit(sublayer, path: name)
            }
        }
        visit(root, path: "")
        return motions
    }
}

extension ChatControllerView {
    var benchmarkFirstViewportReady: Bool {
        guard let list = loomHistoryList?.list, let input = inputView.document,
              list.loomView?.hasPendingUpdate == false,
              bubblesView.headerDocument?.screen.view.hasPendingUpdate == false,
              !input.syncScheduled, !input.view.hasPendingUpdate else { return false }
        let visible = history.visibleRows()
        return !visible.isEmpty && (visible.location ..< NSMaxRange(visible)).contains(where: history.historyRowIsRealized)
    }
}
#endif
