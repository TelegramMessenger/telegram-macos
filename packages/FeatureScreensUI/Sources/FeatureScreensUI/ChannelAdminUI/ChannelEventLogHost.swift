import ChatHistoryModel
import Foundation
import InAppSettings
import InputDataUI
import LoomCore
import LoomAppKit
import LoomUI
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramMedia
import TelegramTheme
import TelegramUtils

func channelEventLogMessageWithTimestamp(_ message: Message, _ timestamp: Int32) -> Message {
    Message(stableId: message.stableId, stableVersion: message.stableVersion, id: message.id, globallyUniqueId: message.globallyUniqueId, groupingKey: message.groupingKey, groupInfo: message.groupInfo, threadId: message.threadId, timestamp: timestamp, flags: message.flags, tags: message.tags, globalTags: message.globalTags, localTags: message.localTags, customTags: [], forwardInfo: message.forwardInfo, author: message.author, text: message.text, attributes: message.attributes, media: message.media, peers: message.peers, associatedMessages: message.associatedMessages, associatedMessageIds: message.associatedMessageIds, associatedMedia: message.associatedMedia, associatedThreadInfo: message.associatedThreadInfo, associatedStories: message.associatedStories)
}

final class ChannelEventLogHost {
    private enum RowID: Hashable { case message(Int64), service(Int64) }
    private struct ServiceVersion: Hashable { let events: [Int64]; let expanded: Bool }
    struct Reveals: Equatable { var deletions: Set<String> = []; var media: Set<String> = [] }
    private struct Snapshot { let entries: [ChannelAdminEventLogEntry]; let hasMore: Bool; let initial: Bool; let complete: Bool }

    static let historySource = "eventlog:history"
    let context: any AccountContextProtocol
    let peer: EnginePeer
    let isGroup: Bool
    let interaction: ChatEventLogInteractionHandle
    let history: ChatEventLogHistoryHandle?
    private let reveals = ValuePromise(Reveals(), ignoreRepeated: true)
    private let snapshot = Promise<Snapshot?>(nil)
    private var query = "", requestID = 0, focusTargets: [Int: ChatFocusTarget] = [:]
    private var audio: APController?, olderCursor: Int?, scrollsToLatestOnNext = false

    init(context: any AccountContextProtocol, peer: EnginePeer) {
        self.context = context
        self.peer = peer
        self.isGroup = !peer._asPeer().isChannel
        let interaction = AppActions.perform(.chatMakeEventLogInteraction, context, (peer.id, peer._asPeer())) ?? ChatEventLogInteractionHandle.fallback(context: context, peerId: peer.id, peer: peer._asPeer())
        self.interaction = interaction
        self.history = AppActions.perform(.chatMakeEventLogHistory, context, ChatEventLogHistoryRequest(interaction: interaction, insets: NSEdgeInsets(top: 74, left: 0, bottom: 60, right: 0))) ?? nil
    }

    var media: LoomNativeControlFactory {
        { [weak self] element, _ in
            guard element.style.image == Self.historySource, let history = self?.history else { return nil }
            return history
        }
    }

    func bind(call: LoomCall, loadMore: @escaping () -> Void, onStatus: @escaping (String) -> Void) -> () -> Void {
        history?.nearTop = { [weak self] in if self?.olderCursor != nil { loadMore() } }
        interaction.executeReplymarkup = { call.send("toggleDeletion", [.string(Self.messageKey($0))]) }
        interaction.revealMedia = { [context] message in
            let permission: String
            if message.isSensitiveContent(platform: "ios", contentSettings: context.contentSettings), !context.contentConfig.sensitiveContentEnabled {
                permission = context.contentConfig.canAdjustSensitiveContent && context.appConfiguration.getBoolValue("need_age_video_verification", orElse: false) ? "verify" : "confirm"
            } else { permission = "reveal" }
            call.send("requestMedia", [.string(Self.messageKey(message.id)), .string(permission)])
        }
        interaction.openInfo = { id, _, _, _ in call.send("openPeer", [.string(String(id.toInt64()))]) }
        interaction.focusMessageId = { [weak self] _, target, _ in
            guard let self else { return }
            self.requestID += 1
            self.focusTargets[self.requestID] = target
            call.send("focusMessage", [.int(self.requestID)])
        }
        interaction.inlineAudioPlayer = { [weak self] controller in
            self?.audio = controller as? APController
            call.send("playAudio", [])
        }
        var presentation: TelegramPresentationTheme?
        return (combineLatest(snapshot.get(), reveals.get(), appearanceSignal) |> deliverOnMainQueue).start(next: { [weak self] snap, reveals, appearance in
            guard let self, let snap else { return }
            let invalidate = presentation !== appearance.presentation
            presentation = appearance.presentation
            let rows = Self.makeRows(snap.entries, reveals: reveals, isGroup: self.isGroup, interaction: self.interaction, query: self.query)
            self.olderCursor = snap.hasMore && snap.complete ? snap.entries.first.map { Int($0.stableId) } : nil
            if let history = self.history {
                if self.scrollsToLatestOnNext, snap.complete {
                    self.scrollsToLatestOnNext = false
                    history.scrollToLatestOnNextUpdate()
                }
                history.update(rows, invalidate: invalidate)
            }
            onStatus(snap.initial ? "loading" : (rows.isEmpty ? "empty" : "history"))
        }).dispose
    }

    func push(_ entries: [ChannelAdminEventLogEntry], hasMore: Bool, initial: Bool, complete: Bool) {
        snapshot.set(.single(Snapshot(entries: entries, hasMore: hasMore, initial: initial, complete: complete)))
    }

    func setQuery(_ value: String) { query = value }
    func latest() { scrollsToLatestOnNext = true }
    func reveal(_ deletions: [String], _ media: [String]) { reveals.set(Reveals(deletions: Set(deletions), media: Set(media))) }
    func openFilters(_ admins: [RenderedChannelParticipant], _ selection: Value, _ call: LoomCall) {
        LoomScreens.present("channel.eventfilter", context: context, native: ["admins": admins, "isChannel": !isGroup, "selection": selection], onResult: { call.send("filtersApplied", [$0]) })
    }
    func openPeer(_ id: PeerId, _ call: LoomCall) {
        guard let navigation = call.ownerScreen?.navigationController else { return }
        AppActions.perform(.channelAdminPushPeerInfo, context, (navigation, id))
    }
    func focusMessage(_ id: Int, _ call: LoomCall) {
        guard let focus = focusTargets.removeValue(forKey: id), let navigation = call.ownerScreen?.navigationController else { return }
        if let page = AppActions.perform(.chatMakePage, context, (peer.id, focus)) { navigation.push(page) }
    }
    func playAudio() {
        guard let audio else { return }
        self.audio = nil
        AppActions.perform(.channelAdminPlayAudio, context, audio)
    }
    func restoreAudio(_ call: LoomCall) {
        guard let audio = AudioPlayerUIHooks.shared.getAudioPlayer(context), let navigation = call.ownerScreen?.navigationController, navigation.hasHeader(.audio) else { return }
        InlineAudioPlayerView.show(.init(controller: audio, context: context), in: navigation)
    }

    static func titleBar(_ screen: LoomScreenController, context: any AccountContextProtocol, peer: EnginePeer) -> LoomEmbeddedScreen? {
        guard let bar = LoomEmbeddedScreen(.bundled(id: "channel.eventlog.header", bundle: .module), environment: screen.environment, account: context, frame: .zero) else { return nil }
        bar.view.runtime.set("peerId", .string(String(peer.id.toInt64())))
        bar.view.runtime.set("peerTitle", .string(peer._asPeer().displayTitle))
        screen.observe("barStatus") { [weak bar] in bar?.view.runtime.set("barStatus", $0) }
        screen.observe("searching") { [weak bar] in _ = bar?.handle("setSearching", [$0]) }
        screen.hostedTextInputResponder = { [weak bar] in bar?.view.textInputResponder(id: "search") }
        bar.onEvent = { [weak bar, weak screen] event, args in
            if event == "focusSearch" { bar?.view.focusField(id: "search") }
            if event == "search" || event == "rightButton" { _ = screen?.handle(event, args) }
        }
        return bar
    }

    private static func messageKey(_ id: MessageId) -> String { "\(id.peerId.toInt64()):\(id.namespace):\(id.id)" }

    static func makeRows(_ entries: [ChannelAdminEventLogEntry], reveals: Reveals, isGroup: Bool, interaction: ChatEventLogInteractionHandle, query: String) -> [ChatEventLogRow] {
        var groups: [[ChannelAdminEventLogEntry]] = [], deleting: [ChannelAdminEventLogEntry] = []
        for entry in entries.reversed() {
            if case .deleteMessage = entry.event.action {
                if let first = deleting.first, first.event.peerId != entry.event.peerId { groups.append(deleting); deleting = [] }
                deleting.append(entry)
            } else {
                if !deleting.isEmpty { groups.append(deleting); deleting = [] }
                groups.append([entry])
            }
        }
        if !deleting.isEmpty { groups.append(deleting) }
        var rows: [ChatEventLogRow] = []
        for group in groups.reversed() {
            guard let entry = group.first, let last = group.last else { continue }
            let deletionID: MessageId? = if case let .deleteMessage(message) = last.event.action { message.id } else { nil }
            let expanded = deletionID.map { reveals.deletions.contains(messageKey($0)) } ?? false
            rows.append(.item(id: RowID.service(entry.event.id), version: ServiceVersion(events: group.map(\.event.id), expanded: expanded), make: { size in
                eventLogServiceRow(size: size, entry: entry, isGroup: isGroup, chatInteraction: interaction, group: group, groupRevealed: expanded, toggleGroup: {
                    if let deletionID { interaction.executeReplymarkup(deletionID) }
                })
            }))
            for current in group.reversed() {
                guard let message = displayMessage(current, deletionID: deletionID, count: group.count, expanded: expanded) else { continue }
                let additional = MessageEntryAdditionalData(highlightFoundText: .init(query: query, isMessage: true), eventLog: current.event, isRevealed: reveals.media.contains(messageKey(message.id)))
                let history = ChatHistoryEntry.MessageEntry(message, MessageIndex(message), true, theme.bubbled ? .bubble : .list, .Full(rank: nil, rankType: .none, header: .normal), nil, ChatHistoryEntryData(nil, additional, AutoplayMediaPreferences.defaultSettings))
                rows.append(.message(history, identity: RowID.message(current.event.id), revision: deletionID != nil && !expanded ? group.count - 1 : 0))
            }
        }
        return rows
    }

    private static func displayMessage(_ entry: ChannelAdminEventLogEntry, deletionID: MessageId?, count: Int, expanded: Bool) -> Message? {
        switch entry.event.action {
        case let .editMessage(previous, current):
            let original = TelegramMediaWebpage(webpageId: MediaId(namespace: 0, id: 0), content: .Loaded(.init(url: "", displayUrl: "", hash: 0, type: "edited", websiteName: L.channel.eventLogOriginalMessage, title: nil, text: previous.text, embedUrl: nil, embedType: nil, embedSize: nil, duration: nil, author: nil, isMediaLargeByDefault: true, imageIsVideoCover: false, image: previous.media.first as? TelegramMediaImage, file: previous.media.first as? TelegramMediaFile, story: nil, attributes: [], instantPage: nil)))
            return current.withUpdatedMedia([original])
        case let .deleteMessage(message):
            guard expanded || deletionID == message.id else { return nil }
            let message = channelEventLogMessageWithTimestamp(message, entry.event.date)
            guard count > 1, !expanded else { return message }
            let markup = ReplyMarkupMessageAttribute(rows: [.init(buttons: [.init(title: L.eventLog.serviceShowMore(count - 1), titleWhenForwarded: nil, action: .text, style: nil)])], flags: [.inline], placeholder: nil)
            return message.withUpdatedReplyMarkupAttribute(markup)
        case let .sendMessage(message): return channelEventLogMessageWithTimestamp(message, entry.event.date)
        case let .updatePinned(message): return message.map { channelEventLogMessageWithTimestamp($0, entry.event.date) }
        default: return nil
        }
    }
}

extension ChatEventLogHistoryHandle: @retroactive LoomNativeControl {
    public func update(_ element: Element, theme: LoomTheme, animated: Bool) {}
}
