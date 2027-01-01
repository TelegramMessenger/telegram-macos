import ChatCore
import FoundationUtils
import HostedRows
import InputDataUI
import LoomApp
import LoomUI
import PlatformServices
import SwiftSignalKit
import TelegramCore
import TelegramTheme
import TelegramUtils

final class ChatHistoryPhotos {
    private unowned let pins: ChatHistoryPins
    private var list: ChatLoomHistoryList? { pins.list }
    var images: ChatLoomDrawnChromeAvatars? { list?.drawnRows.images.chrome }
    private var reveals: Value = .null
    private var facts: [Int: (item: ObjectIdentifier, empty: Bool, photo: Bool, value: Value)] = [:]
    private var names: [EnginePeer.Id: (look: [AnyHashable], name: String)] = [:]
    private let menuBinding = ChatAvatarMenuBinding()
    private var press: PlatformInputEvent?

    var isEnabled = false {
        didSet { if oldValue != isEnabled { update() } }
    }

    init(_ pins: ChatHistoryPins) { self.pins = pins }

    func metricsChanged() {
        facts = [:]
        update()
    }

    func update() {
        guard let list else { return }
        let items = isEnabled ? list.lastList : []
        guard let first = items.lazy.compactMap({ $0 as? any ChatFloatingAvatarRow }).first else { return pins.send("historyPhotos", [.null, .list([])], .bool(false)) }
        let metrics = ChatHistoryMetrics.current
        pins.send("historyPhotos", [.record([
            "size": .double(metrics.avatarSize), "shift": .double(metrics.avatarShift),
            "lift": .double(ChatHistoryMetrics.bubbleRowMargins / 2 + metrics.avatarLift), "mirror": .bool(LoomPlatformView.interfaceRightToLeft),
            "selecting": .bool(first.chatInteraction.presentation.isSelecting), "lite": .bool(isLite(.animations))
        ]), .list(rows(items, over: list))], .bool(pins.animatesChange))
    }

    func reveal(released: Bool = false) {
        guard let list, let view = pins.view else { return }
        var next: Value = .null
        if list.hasDrawnReveals, let rows = list.historyRows, rows.count == list.lastList.count {
            var tops: [String: Value] = [:], moved: [Value] = []
            let range = rows.newestRange(intersecting: 0 ... rows.viewportHeight)
            for index in range.location ..< range.location + range.length {
                let item = list.lastList[index], top = rows.top(newest: index), bottom = top + rows.height(newest: index)
                tops[String(list.key(for: item))] = .list([.double(top), .double(bottom)])
                if let row = item as? any ChatFloatingAvatarRow, let offset = list.drawnRevealOffset(for: row) { moved.append(.list([.double(top), .double(bottom), .double(offset)])) }
            }
            next = .record(["rows": .record(LoomRecord(tops)), "moved": .list(moved)])
        }
        guard reveals != next else { return }
        reveals = next
        view.dispatch("photoReveals", [next, .bool(released)]); view.updateNow()
    }

    func storySlot(for messageId: EngineMessage.Id?) -> ObjectIdentifier? {
        guard let messageId, let list, let start = list.lastList.firstIndex(where: { ($0 as? ChatHistoryMessageRow)?.messages.contains { $0.id == messageId } == true }) else { return nil }
        for index in stride(from: start, through: 0, by: -1) {
            let key = list.key(for: list.lastList[index])
            if let slot = pins.view?.interactionView(id: "sender-image:\(key)") ?? list.root.interactionView(id: "sender-image:\(key)") { return ObjectIdentifier(slot) }
        }
        return nil
    }

    private func rows(_ items: [HostedRowItem], over list: ChatLoomHistoryList) -> [Value] {
        let known = facts, images = list.drawnRows.images.chrome
        facts = [:]
        facts.reserveCapacity(items.count)
        return items.reversed().map { item in
            let key = list.key(for: item), empty = item.height <= 0, photo = (item as? any ChatFloatingAvatarRow)?.canHasFloatingPhoto == true
            let old = known[key].flatMap { $0.item == ObjectIdentifier(item) && $0.empty == empty && $0.photo == photo ? $0.value : nil }
            let value = old ?? row(item, key: key, empty: empty, images: images)
            facts[key] = (ObjectIdentifier(item), empty, photo, value)
            return value
        }
    }

    private func row(_ item: HostedRowItem, key: Int, empty: Bool, images: ChatLoomDrawnChromeAvatars?) -> Value {
        var value: LoomRecord = ["key": .int(key), "empty": .bool(empty)]
        if let row = item as? any ChatFloatingAvatarRow, row.canHasFloatingPhoto, let author = row.lastMessage?.author?.id {
            let peer = row.peer, short: Bool
            if case .Short = row.itemType { short = true } else { short = false }
            value = Self.sender(peer, row: row).merging([
                "key": .int(key), "author": .string(String(author.toInt64())), "short": .bool(short), "bubbled": .bool(row.isBubbled),
                "gap": .double(row.bubbleGapDelta), "inset": .double(row.leftInset),
                "image": peer.map { .string(ChatHistoryPinSources.photoPrefix + image($0, row: row, images: images)) } ?? .null,
            ])
        }
        return .record(value)
    }

    static func sender(_ peer: EngineRawPeer?, row: (any ChatFloatingAvatarRow)?) -> LoomRecord {
        let stats = row?.entry.additionalData.authorStoryStats, ns = row?.message?.id.peerId.namespace
        return [
            "tooltip": row?.nameHide.map(Value.string) ?? .null, "title": .string(peer?.displayTitle ?? ""),
            "menu": .bool(peer?.id.id._internalGetInt64Value() != 0), "premium": .bool(peer?.isPremium == true), "video": .bool(peer?.hasVideo == true),
            "storyStats": .bool(stats != nil), "storyCount": .int(stats?.totalCount ?? 0), "storyUnseen": .int(stats?.unseenCount ?? 0),
            "storyClose": .bool(stats?.hasUnseenCloseFriends == true), "storyLive": .bool(stats?.hasLiveItems == true),
            "ownPeer": .bool(row?.context.peerId == peer?.id), "hasMessage": .bool(ns != nil),
            "groupMessage": .bool(ns == Namespaces.Peer.CloudChannel || ns == Namespaces.Peer.CloudGroup)
        ]
    }

    private func image(_ peer: EngineRawPeer, row: any ChatFloatingAvatarRow, images: ChatLoomDrawnChromeAvatars?) -> String {
        let look: [AnyHashable] = [peer.smallProfileImage?.resource.id.stringRepresentation ?? "", peerDisplayLetters(peer), row.presentation.contentFilter]
        let base = ChatLoomDrawnChromeAvatars.name(peer, message: row.message)
        let known = names[peer.id].flatMap { $0.look == look ? $0.name : nil }
        let name = known ?? (base.hasPrefix(ChatLoomDrawnChromeAvatars.messagePrefix) ? base + "#\(look.hashValue)" : base)
        images?.register([(peer: peer, message: row.message, name: name, frame: .zero)], account: row.context.account)
        names[peer.id] = (look, name)
        return name
    }

    func layer(_ source: String) -> LoomHostedLayer? {
        ChatLoomAvatarVideo.make(source) { list?.item(for: $0) as? any ChatFloatingAvatarRow }
    }

    func perform(_ name: String, _ arguments: [Value], in host: (any LoomPageView)? = nil) -> Bool {
        guard ["openAuthor", "selectMessage", "photoPress", "photoHold", "photoMenu", "senderStories", "listSender"].contains(name) else { return false }
        guard let view = host ?? pins.view, let key = arguments.first?.asInt, let row = list?.item(for: key) as? any ChatFloatingAvatarRow, let peer = row.peer else { return true }
        let progress: (Signal<Never, NoError>) -> Void = { [weak view] signal in
            trackStoryOpening(signal) { [weak view] show in view?.set("senderLoading", show ? .int(key) : .null) }
        }
        switch name {
        case "listSender":
            view.dispatch("activateListSender", [.int(key), .bool(row.chatInteraction.presentation.isSelecting)])
        case "senderStories":
            if let id = row.message?.id { row.chatInteraction.openChatPeerStories(id, peer.id, progress) }
        case "openAuthor", "selectMessage":
            Hosts.current.controlClickHandled()
            if name == "openAuthor" { row.openInfo() } else { row.chatInteraction.toggleUnderMouseMessage() }
        case "photoPress":
            press = arguments.last?.isTruthy == true ? Platform.current.input.currentEvent : nil
        case "photoHold", "photoMenu":
            guard let event = name == "photoHold" ? press : view.menuInput, event.hostWindow === view.hostWindow,
                  name == "photoHold" ? event.kind == .mouseDown : event.clickCount == 1 else { break }
            let context = ChatAvatarContextMenu.menuContext(row, peer: EnginePeer(peer))
            let factory = ChatAvatarContextMenu.photoContextMenu(row, peer: EnginePeer(peer), setOpenProgress: progress)
            let menu = menuBinding.update(factory, context: context) { [weak self] in
                guard let item = self?.list?.item(for: key) as? any ChatFloatingAvatarRow, let current = item.peer else { return false }
                return ChatAvatarContextMenu.menuContext(item, peer: EnginePeer(current)) == context
            }
            if let menu = menu?() { view.showMenu(menu, event: event) }
        default: break
        }
        return true
    }
}
