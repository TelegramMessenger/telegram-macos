import Foundation
import LoomCore
import Postbox
import SwiftSignalKit
import TelegramCore

struct ClientTopic {
    let id: Int64
    let data: MessageHistoryThreadData
    let message: Message?
    var isPinned = false
    var isMuted = false
}

struct ClientForum {
    var peer: Peer?
    var isLoading = false
    var topics: [ClientTopic] = []
}

enum ClientTopicView { case none, list, tabs, chat }

struct ClientTopicIcon: Equatable {
    private static let prefix = "chatlist-topic:"

    let isActive: Bool
    let file: Int64
    let color: Int32
    let isGeneral: Bool
    let title: String

    private init(isActive: Bool, file: Int64 = 0, color: Int32 = 0, isGeneral: Bool = false, title: String = "") {
        (self.isActive, self.file, self.color, self.isGeneral, self.title) = (isActive, file, color, isGeneral, title)
    }

    init?(_ name: String) {
        switch ClientTopicMark(name: name) {
        case let .emoji(id)?: self.init(isActive: false, file: id)
        case let .letter(color, title)?: self.init(isActive: false, color: color, title: title)
        case .general?: self.init(isActive: false, isGeneral: true)
        case nil:
            guard name.hasPrefix(Self.prefix) else { return nil }
            let parts = name.dropFirst(Self.prefix.count).split(separator: ":", maxSplits: 4, omittingEmptySubsequences: false)
            guard parts.count == 5, let file = Int64(parts[1]), let color = Int32(parts[2]) else { return nil }
            self.init(isActive: parts[0] == "1", file: file, color: color, isGeneral: parts[3] == "1", title: String(parts[4]))
        }
    }

    static func suffix(_ id: Int64, _ info: EngineMessageHistoryThread.Info) -> String { ":\(info.icon ?? 0):\(info.iconColor):\(id == 1 ? 1 : 0):\(info.title)" }

    static func plain(_ id: Int64, _ info: EngineMessageHistoryThread.Info) -> String { prefix + "0" + suffix(id, info) }
}

final class ClientTopics {
    enum Route: Equatable { case chat(PeerAndThreadId), topics(PeerId) }

    private unowned let app: ClientApp
    private let account: Account
    private let engine: TelegramEngine
    private let labels: ClientLabels
    private let media: ClientMedia
    private var icons: [String: Screen] = [:]

    init(_ app: ClientApp, account: Account, media: ClientMedia) {
        (self.app, self.account, self.media) = (app, account, media)
        engine = TelegramEngine(account: account)
        labels = ClientLabels(app.strings, events: app.events, account: account.peerId)
    }

    static func view(_ peer: Peer?, _ cached: CachedPeerData?) -> ClientTopicView {
        guard let channel = peer as? TelegramChannel, channel.flags.contains(.isForum) else { return .none }
        if channel.flags.contains(.displayForumAsTabs) { return .tabs }
        return (cached as? CachedChannelData)?.viewForumAsMessages.knownValue == true ? .chat : .list
    }

    static func isListed(_ peer: Peer?, _ cached: CachedPeerData?) -> Bool { view(peer, cached) == .list }

    static func separates(_ message: Message, after other: Message) -> Bool {
        message.threadId != other.threadId && message.threadId != nil && message.associatedThreadInfo != nil
    }

    func route(_ peerId: PeerId, _ message: Message?) -> Signal<Route, NoError> {
        account.postbox.transaction { transaction in
            guard Self.isListed(transaction.getPeer(peerId), transaction.getPeerCachedData(peerId: peerId)) else { return .chat(PeerAndThreadId(peerId: peerId, threadId: nil)) }
            return message.map { .chat(PeerAndThreadId(peerId: peerId, threadId: $0.threadId)) } ?? .topics(peerId)
        }
    }

    func forum(_ peerId: PeerId) -> Signal<ClientForum, NoError> {
        let key = PostboxViewKey.messageHistoryThreadIndex(id: peerId, summaryComponents: ChatListEntrySummaryComponents(counterKinds: [])), chat = PostboxViewKey.basicPeer(peerId)
        return account.postbox.combinedView(keys: [key, chat]) |> map { views in
            guard let view = views.views[key] as? MessageHistoryThreadIndexView else { return ClientForum(isLoading: true) }
            let peer = (views.views[chat] as? BasicPeerView)?.peer, isManaged = (peer as? TelegramChannel)?.hasPermission(.manageTopics) == true
            return ClientForum(peer: peer, isLoading: view.isLoading, topics: view.items.compactMap { item in
                guard let data = item.info.get(MessageHistoryThreadData.self), !data.isHidden || isManaged else { return nil }
                return ClientTopic(id: item.id, data: data, message: item.topMessage, isPinned: item.pinnedIndex != nil, isMuted: data.isMuted(in: view.peerNotificationSettings))
            })
        }
    }

    func row(_ topic: ClientTopic, of peerId: PeerId, typing: String) -> [String: Value] {
        let title = topic.data.info.title, unread = topic.data.incomingUnreadCount
        let fields: [String: Value] = [
            "id": .string(PeerAndThreadId(peerId: peerId, threadId: topic.id).row), "kind": "chat", "peerKind": "topic", "peerId": .string(String(peerId.toInt64())), "avatar": "", "title": .string(title), "titleColor": "text", "label": .string(title),
            "topicIcon": .string(ClientTopicIcon.suffix(topic.id, topic.data.info)), "topic": "", "inset": 50, "typing": .string(typing), "badge": .string(unread > 0 ? String(unread) : topic.data.isMarkedUnread ? " " : ""),
            "tags": [], "timer": "", "canMove": false, "pinned": .bool(topic.isPinned), "muted": .bool(topic.isMuted), "online": false, "closed": .bool(topic.data.isClosed && topic.message != nil), "closedTopic": .bool(topic.data.isClosed),
        ]
        var row = labels.line(topic.message, group: true).merging(fields) { $1 }
        if row["sending"] != nil { row["outgoingRead"] = .bool(topic.message.map { $0.id.id <= topic.data.maxOutgoingReadId } ?? false) }
        return row
    }

    func menu(_ place: PeerAndThreadId, _ show: @escaping ([String: Value], Set<String>, @escaping (Value) -> Void) -> Void) {
        let _ = (forum(place.peerId) |> take(1) |> deliverOnMainQueue).start(next: { [weak self] forum in
            guard let topic = forum.topics.first(where: { $0.id == place.threadId }), let channel = forum.peer as? TelegramChannel else { return }
            let facts: [String: Value] = [
                "kind": "topic", "unread": .bool(topic.data.incomingUnreadCount > 0 || topic.data.isMarkedUnread), "pinMessages": .bool(channel.hasPermission(.pinMessages)), "pinned": .bool(topic.isPinned), "muted": .bool(topic.isMuted),
                "general": .bool(topic.id == 1), "generalHidden": .bool(topic.data.isHidden), "manageTopics": .bool(channel.hasPermission(.manageTopics)), "ownedByMe": .bool(topic.data.isOwnedByMe), "closed": .bool(topic.data.isClosed),
                "deleteMessages": .bool(channel.hasPermission(.deleteAllMessages)),
            ]
            show(facts, ["read", "pin", "mute", "generalHidden", "closeTopic", "delete"]) { self?.perform(ClientMenus.name($0), topic, place) }
        })
    }

    private func perform(_ action: String, _ topic: ClientTopic, _ place: PeerAndThreadId) {
        let peers = engine.peers, id = place.peerId, failed: (EditForumChannelTopicError) -> Void = { [weak self] _ in self?.tell("UnknownError") }
        switch action {
        case "read": let _ = engine.messages.markForumThreadAsRead(peerId: id, threadId: topic.id).start()
        case "mute": let _ = peers.togglePeerMuted(peerId: id, threadId: topic.id).start()
        case "generalHidden": let _ = (peers.setForumChannelTopicHidden(id: id, threadId: topic.id, isHidden: !topic.data.isHidden) |> deliverOnMainQueue).start(error: failed)
        case "closeTopic": let _ = (peers.setForumChannelTopicClosed(id: id, threadId: topic.id, isClosed: !topic.data.isClosed) |> deliverOnMainQueue).start(error: failed)
        case "pin":
            let _ = (peers.toggleForumChannelTopicPinned(id: id, threadId: topic.id) |> deliverOnMainQueue).start(error: { [weak self] error in
                if case let .limitReached(limit) = error { self?.tell("ChatList.Context.PinError.Topics", limit) } else { self?.tell("UnknownError") }
            })
        case "delete":
            app.ask(ClientDialog(title: topic.data.info.title, text: labels.text("Chat.Context.DeleteTopic"), ok: labels.text("ChatList.Context.Delete"), destructive: true)) {
                guard $0 == "ok" else { return }
                let _ = peers.removeForumChannelThread(id: id, threadId: topic.id).start()
            }
        default: break
        }
    }

    private func tell(_ key: String, _ count: Int? = nil) {
        app.ask(ClientDialog(text: count.flatMap { app.strings.formatted(key, [.int($0)]) } ?? labels.text(key), single: true)) { _ in }
    }

    func draw(_ name: String, _ canvas: Canvas, _ rect: CGRect, on screen: Screen?) -> Bool {
        guard let icon = ClientTopicIcon(name) else { return false }
        if icon.file != 0 {
            media.custom(icon.file, nil)
            return media.draw(ClientMedia.emoji + String(icon.file), canvas, rect, on: screen)
        }
        var inner = canvas
        inner.t = Affine.translation(Double(rect.minX), Double(rect.minY)).then(canvas.t)
        picture(icon, side: Int(rect.width), on: screen)?.frame(rect.size, scale: Screen.scale, time: 0, on: inner)
        return true
    }

    private func picture(_ icon: ClientTopicIcon, side: Int, on screen: Screen?) -> Screen? {
        let letter = icon.title.prefix(1).uppercased(), key = icon.isGeneral ? "\(icon.isActive) \(side)" : "\(letter) \(icon.color) \(side)"
        if let known = icons[key] { return known }
        let measure = ClientMeasure()
        let made = icon.isGeneral ? try? app.screen("client.general", background: Self.clear, state: ["active": .bool(icon.isActive), "side": .int(side)], libraries: { _ in })
            : try? app.screen("theme.topic-icon", background: Self.clear, state: ["title": .string(letter), "color": .int(Int(icon.color)), "side": .int(side)], libraries: measure.install)
        measure.screen = made
        made?.parent = screen
        icons[key] = made
        return made
    }

    private static let clear = "#00000000"
}

extension PeerAndThreadId {
    var row: String { threadId.map { "topic-\(peerId.toInt64())-\($0)" } ?? "chat-\(peerId.toInt64())" }

    init?(row: String) {
        if row.hasPrefix("chat-"), let id = Int64(row.dropFirst(5)) {
            self.init(peerId: PeerId(id), threadId: nil)
        } else if row.hasPrefix("topic-"), let cut = row.lastIndex(of: "-"), let id = Int64(row[..<cut].dropFirst(6)), let thread = Int64(row[row.index(after: cut)...]) {
            self.init(peerId: PeerId(id), threadId: thread)
        } else {
            return nil
        }
    }
}

extension ClientLabels {
    func line(_ message: Message?, group: Bool) -> [String: Value] {
        let incoming = message?.effectivelyIncoming(account) ?? true, event = message.flatMap { self.event($0) }, isService = event != nil
        let sender = !group || isService ? "" : incoming ? message?.author.map(title) ?? "" : text("ChatList.You")
        var line: [String: Value] = ["date": .string(message.map { brief($0.timestamp) } ?? ""), "senderName": .string(sender), "senderAvatar": "", "failed": .bool(message?.flags.contains(.Failed) == true),
                                     "text": event?.runs.map(Value.list) ?? [["text": .string(message.map { preview($0).replacingOccurrences(of: "\n", with: " ") } ?? "")]]]
        if let message, !incoming, !isService, message.id.peerId != account { line["sending"] = .bool(message.flags.contains(.Unsent) || message.flags.contains(.Sending)) }
        return line
    }
}
