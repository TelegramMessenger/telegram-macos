import LocalAnimations; import Foundation; import PlatformServices; import InAppSettings; import FeatureNavigation
import LoomCore
import LoomUI
import InputDataUI
import TelegramContext
import TelegramCore
import TelegramUtils
import SwiftSignalKit

final class ChatListRowLoomMenu {
    private var presentationRevision = 0
    private var menu: ChatListRowMenu?

    func present(_ menu: ChatListRowMenu, in view: any LoomPageView, options: LoomMenuOptions, show: (Value) -> Void) {
        guard view.window != nil, !LoomMenuPresenter.isShown else { return }
        self.menu = menu
        presentationRevision &+= 1
        let revision = presentationRevision
        var options = options
        let (onShow, onClose) = (options.onShow, options.onClose)
        options.onShow = {
            menu.opened()
            onShow?()
        }
        options.onClose = { [weak self] in
            onClose?()
            DispatchQueue.main.async { [weak self] in
                guard let self, self.presentationRevision == revision else { return }
                self.menu = nil
            }
        }
        view.withMenu(options) { show(menu.record) }
        if !LoomMenuPresenter.isShown { self.menu = nil }
    }

    func pick(_ id: Value) {
        let menu = self.menu
        self.menu = nil
        menu?.perform(id)
    }

    func hover(_ id: Value) { menu?.hover(id) }

    static func configureMedia(in options: inout LoomMenuOptions, for peers: [EnginePeer], context: any AccountContextProtocol) {
        guard !peers.isEmpty else { return }
        let avatars = LoomPeerAvatars.make(account: context.account)
        avatars.replacePeers(peers.map { $0._asPeer() })
        options.images = avatars
    }
}

struct ChatListRowMenu {
    let record: Value
    var opened: () -> Void = {}
    let perform: (Value) -> Void
    var hover: (Value) -> Void = { _ in }
    var artwork: [EmojiFrameRegistration] = []

    static func birthdays(_ peers: [EnginePeer], accountId: EnginePeer.Id, open: @escaping (EnginePeer.Id) -> Void) -> ChatListRowMenu {
        let records: [Value] = peers.map { $0._asPeer() }.enumerated().map { index, peer in
            var fields: LoomRecord = ["id": .int(index), "title": .string(peer.displayTitle), "image": .string(LoomPeerAvatars.name(peer.id))]
            if peer.id != accountId, peer.isVerified || peer.isScam || peer.isFake || peer.isPremium || peer.emojiStatus != nil {
                fields["nameMarks"] = .record(LoomPeerRecord.marks(peer))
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

    static func folderRecords(_ filters: [ChatListFilter], peer: EnginePeer, state: SearchPeerFolderState, styled: Bool = true, showTags: Bool, files: [Int64: TelegramMediaFile], context: any AccountContextProtocol, artwork: inout [EmojiFrameRegistration]) -> [Value] {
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
                let title = item.titleEmoji(context: context, files: files, artwork: &artwork)
                record[styled ? "entities" : "searchEntities"] = title.entities
                record["emoticon"] = .string(emoticon ?? "")
                record["templateId"] = title.template.map(Value.string)
            }
            return .record(LoomRecord(record))
        }
    }
}
