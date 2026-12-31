import LocalAnimations; import Foundation; import PlatformServices; import InAppSettings; import FeatureNavigation
import InlineStickerLayer
import LoomCore
import LoomUI
import InputDataUI
import TelegramContext
import TelegramCore
import TelegramUtils
import SwiftSignalKit

final class ChatListRowLoomMenu {
    let bridge = LoomContextMenuRecords()
    private var presentationRevision = 0

    func records(_ items: [ContextMenuItem]) -> Value? { bridge.records(items) }

    private var dataMenu: ChatListRowMenu?

    func present(_ items: [ContextMenuItem], in view: any LoomPageView, options: LoomMenuOptions, show: (Value) -> Void) {
        guard !items.isEmpty, view.window != nil, !LoomMenuPresenter.isShown, let records = records(items) else { return }
        dataMenu = nil
        present(in: view, options: options, clear: { [weak self] in _ = self?.bridge.records([]) }) { show(records) }
    }

    func present(_ menu: ChatListRowMenu, in view: any LoomPageView, options: LoomMenuOptions, show: (Value) -> Void) {
        guard view.window != nil, !LoomMenuPresenter.isShown else { return }
        _ = bridge.records([])
        dataMenu = menu
        var options = options
        let onShow = options.onShow
        options.onShow = {
            menu.opened()
            onShow?()
        }
        present(in: view, options: options, clear: { [weak self] in self?.dataMenu = nil }) { show(menu.record) }
    }

    private func present(in view: any LoomPageView, options: LoomMenuOptions, clear: @escaping () -> Void, show: () -> Void) {
        presentationRevision &+= 1
        let revision = presentationRevision
        var options = options
        let onClose = options.onClose
        options.onClose = { [weak self] in
            onClose?()
            DispatchQueue.main.async { [weak self] in
                guard let self, self.presentationRevision == revision else { return }
                clear()
            }
        }
        view.withMenu(options) { show() }
        if !LoomMenuPresenter.isShown { clear() }
    }

    func pick(_ id: Value) {
        if let menu = dataMenu {
            dataMenu = nil
            menu.perform(id)
        } else {
            bridge.pick(id)
        }
    }

    func hover(_ id: Value) {
        if let menu = dataMenu { menu.hover(id) }
        else { _ = bridge.hover(id) }
    }

    static func emojiImages(context: any AccountContextProtocol, tint: LoomColor? = nil) -> LoomImageSource {
        let images = LoomImagePipeline()
        images.inlineMediaFactory = { [weak context] id, size, defaultTint in
            guard let context else { return nil }
            let animated = !id.hasSuffix(":still")
            let fileId = animated ? id : String(id.dropLast(":still".count))
            return LoomAnimatedEmoji.make(fileId, size: size, tint: tint ?? defaultTint, context: context, animated: animated)
        }
        return images
    }

    static func configureMedia(in options: inout LoomMenuOptions, for peers: [EnginePeer], context: any AccountContextProtocol) {
        let images = emojiImages(context: context)
        options.images = images
        guard !peers.isEmpty else { return }
        let avatars = LoomPeerAvatars.make(account: context.account, fallback: images)
        avatars.replacePeers(peers.map { $0._asPeer() })
        options.images = avatars
        options.layers = { [weak context, weak avatars] element in
            guard let context else { return nil }
            return LoomEmojiStatusLayer.make(element, avatars: avatars as? any LoomPeerLookup, context: context)
        }
    }
}

struct ChatListRowMenu {
    let record: Value
    var opened: () -> Void = {}
    let perform: (Value) -> Void
    var hover: (Value) -> Void = { _ in }

    static func birthdays(_ peers: [EnginePeer], accountId: EnginePeer.Id, open: @escaping (EnginePeer.Id) -> Void) -> ChatListRowMenu {
        let records: [Value] = peers.map { $0._asPeer() }.enumerated().map { index, peer in
            var fields: LoomRecord = ["id": .int(index), "title": .string(peer.displayTitle), "image": .string(LoomPeerAvatars.name(peer.id))]
            if peer.id != accountId, let size = PremiumStatusControl.controlSize(peer, false, left: false) {
                fields["nameMark"] = .record([
                    "source": .string(LoomEmojiStatusLayer.prefix + String(peer.id.toInt64())),
                    "width": .double(size.width), "height": .double(size.height),
                    "label": .string(PremiumStatusControl.accessibilityLabel(peer, left: false) ?? "")
                ])
            }
            return .record(fields)
        }
        return ChatListRowMenu(record: .list(records), perform: { id in
            guard let index = id.asInt, peers.indices.contains(index) else { return }
            open(peers[index].id)
        })
    }

    static func action(_ id: Value) -> String { id.asList?.first?.text ?? "" }

    static func argument(_ id: Value) -> Value? { id.asList?.dropFirst().first }

    static func mute(_ id: Value, context: any AccountContextProtocol, peerId: EnginePeer.Id, threadId: Int64?) {
        let mute: (PeerMuteRules.Change) -> Void = { change in
            _ = context.engine.peers.updatePeerMuteSetting(peerId: peerId, threadId: threadId, muteInterval: change.muteInterval).start()
        }
        if let seconds = argument(id)?.asInt { return mute(PeerMuteRules.Change(seconds: seconds)) }
        presentDateSelector(context: context, window: context.window, request: .date(title: L.chatList.muteUntilTitle, doneTitle: L.chatList.muteUntilOK), selectedAt: { date, _ in mute(.until(date)) })
    }

    static func soundId(_ sound: PeerMessageSound) -> String {
        switch sound {
        case .default: return "default"
        case .none: return "none"
        case let .bundledModern(id): return "modern:\(id)"
        case let .bundledClassic(id): return "classic:\(id)"
        case let .cloud(fileId): return "cloud:\(fileId)"
        }
    }

    static func sound(id: String) -> PeerMessageSound? {
        switch id {
        case "default": return .default
        case "none": return PeerMessageSound.none
        default:
            let parts = id.split(separator: ":", maxSplits: 1)
            guard parts.count == 2 else { return nil }
            switch parts[0] {
            case "modern": return Int32(parts[1]).map { .bundledModern(id: $0) }
            case "classic": return Int32(parts[1]).map { .bundledClassic(id: $0) }
            case "cloud": return Int64(parts[1]).map { .cloud(fileId: $0) }
            default: return nil
            }
        }
    }

    static func folderRecords(_ filters: [ChatListFilter], peer: EnginePeer, state: SearchPeerFolderState, styled: Bool = true, showTags: Bool, files: [Int64: TelegramMediaFile]) -> [Value] {
        filters.compactMap { item -> Value? in
            guard case let .filter(_, _, emoticon, data) = item else { return nil }
            var record: [String: Value] = [
                "id": .int(Int(item.folderId)), "title": .string(item.title),
                "included": .bool(searchPeerFolderContains(item, peer: peer, state: state)),
                "categories": .bool(!data.categories.isEmpty), "includeCount": .int(data.includePeers.peers.count),
            ]
            let icon = FolderIcon(item).emoticon
            record["folderIcon"] = .string(icon.iconName)
            if showTags, let color = data.color { record["tagColor"] = .int(Int(color.rawValue)) }
            if styled { record["icon"] = .string(icon.drawable.rawValue) }
            if !item.entities.isEmpty {
                record[styled ? "entities" : "searchEntities"] = LoomInputRichText.displayRecords(item.entities)
                record["animated"] = .bool(item.enableAnimations)
                record["emoticon"] = .string(emoticon ?? "")
                if let id = item.titlePrefixFileId, let file = files[id], file.isCustomTemplateEmoji && file.isAnimatedSticker {
                    record["templateId"] = .string(String(id))
                }
            }
            return .record(LoomRecord(record))
        }
    }
}

final class ChatListRowMenuPlugins {
    private let bridge = LoomContextMenuRecords()
    let records: Value

    init(_ items: [ContextMenuItem]) {
        guard !items.isEmpty, let records = bridge.records(items) else {
            self.records = .list([])
            return
        }
        self.records = ChatListRowMenuPlugins.tagged(records)
    }

    func pick(_ id: Value) {
        guard let index = ChatListRowMenu.argument(id) else { return }
        bridge.pick(index)
    }

    private static func tagged(_ value: Value) -> Value {
        guard let list = value.asList else { return value }
        return .list(list.map { item in
            guard case let .record(fields) = item else { return item }
            var record = fields
            if let id = record["id"], id != .null { record["id"] = .list([.string("plugin"), id]) }
            if let items = record["items"] { record["items"] = tagged(items) }
            return .record(record)
        })
    }
}
