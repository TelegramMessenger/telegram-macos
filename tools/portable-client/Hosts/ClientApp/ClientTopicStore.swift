import Foundation
import LoomCore
import LoomTelegramAPI
import Postbox
import SwiftSignalKit
import TelegramCore
import TelegramEngineBackend

protocol ClientTopicStore: AnyObject {
    func icons() -> Signal<[StickerPackItem], NoError>
    func create(_ id: PeerId, title: String, color: Int32, icon: Int64?) -> Signal<Int64, ClientFailure>
    func edit(_ id: PeerId, _ topic: Int64, title: String, icon: Int64?) -> Signal<Never, ClientFailure>
    func hide(_ id: PeerId, _ topic: Int64, _ isHidden: Bool) -> Signal<Never, ClientFailure>
    func setForum(_ id: PeerId, _ isForum: Bool, tabs: Bool, sidebar: Bool) -> Signal<Never, ClientFailure>
}

final class ClientEngineTopics: ClientTopicStore {
    private let engine: TelegramEngine

    init(_ engine: TelegramEngine) { self.engine = engine }

    private func done<T, E>(_ signal: Signal<T, E>) -> Signal<T, ClientFailure> { signal |> mapError { _ in .text("UnknownError") } }

    func icons() -> Signal<[StickerPackItem], NoError> {
        engine.stickers.loadedStickerPack(reference: .iconTopicEmoji, forceActualized: false) |> mapToSignal { pack in
            if case let .result(_, items, _) = pack { return .single(items) }
            return .complete()
        }
    }

    func create(_ id: PeerId, title: String, color: Int32, icon: Int64?) -> Signal<Int64, ClientFailure> {
        done(engine.peers.createForumChannelTopic(id: id, title: title, iconColor: color, iconFileId: icon))
    }

    func edit(_ id: PeerId, _ topic: Int64, title: String, icon: Int64?) -> Signal<Never, ClientFailure> {
        done(engine.peers.editForumChannelTopic(id: id, threadId: topic, title: title, iconFileId: icon))
    }

    func hide(_ id: PeerId, _ topic: Int64, _ isHidden: Bool) -> Signal<Never, ClientFailure> {
        done(engine.peers.setForumChannelTopicHidden(id: id, threadId: topic, isHidden: isHidden))
    }

    func setForum(_ id: PeerId, _ isForum: Bool, tabs: Bool, sidebar: Bool) -> Signal<Never, ClientFailure> {
        done(engine.peers.setChannelForumMode(id: id, isForum: isForum, displayForumAsTabs: tabs, displayForumAsSidebar: sidebar))
    }
}

final class ClientTopicWrites {
    private static let colors: [Int32] = [0x6fb9f0, 0xffd67e, 0xcb86db, 0x8eee98, 0xff93b2, 0xfb6f5f]

    let store: ClientTopicStore
    private let engine: TelegramEngine

    init(_ engine: TelegramEngine, store: ClientTopicStore) { (self.engine, self.store) = (engine, store) }

    func read(_ fields: LoomReadRequest.Fields) -> Signal<Value, NoError>? {
        switch fields {
        case let .forum(id):
            return Int64(id).map { engine.data.subscribe(TelegramEngine.EngineData.Item.Peer.Peer(id: PeerId($0))) |> map { Self.forum($0?._asPeer()) } }
        case .topicEmoji: return .single([]) |> then(store.icons() |> map { .list($0.map { .string(String($0.file.fileId.id)) }) })
        default: return nil
        }
    }

    func write(_ fields: LoomWriteRequest.Fields) -> Signal<Value, ClientFailure>? {
        func peer(_ id: String) -> PeerId { PeerId(Int64(id) ?? 0) }
        func answer(_ change: Signal<Never, ClientFailure>) -> Signal<Value, ClientFailure> { change |> map { _ in .null } }
        switch fields {
        case let .createForumTopic(id, title, icon, color):
            let color = color.flatMap(Int32.init(exactly:)) ?? Self.colors.randomElement() ?? Self.colors[0]
            return store.create(peer(id), title: title, color: color, icon: icon.flatMap { Int64($0) }) |> map { .string(String($0)) }
        case let .editForumTopic(id, topic, title, icon, hidden):
            guard let topic = Int64(topic) else { return .fail(.text("UnknownError")) }
            let named = title.map { store.edit(peer(id), topic, title: $0, icon: icon.flatMap { Int64($0) }) } ?? .complete()
            return answer(named |> then(hidden.map { store.hide(peer(id), topic, $0) } ?? .complete()))
        case let .setForum(id, enabled, tabs, sidebar): return answer(store.setForum(peer(id), enabled, tabs: tabs, sidebar: sidebar))
        default: return nil
        }
    }

    static func forum(_ peer: Peer?) -> Value {
        let channel = peer as? TelegramChannel, group = peer as? TelegramGroup
        let facts: Value = channel.map { channel in
            ["isForum": .bool(channel.flags.contains(.isForum)), "displayForumAsSidebar": .bool(channel.flags.contains(.displayForumAsSidebar)),
             "displayForumAsTabs": .bool(channel.flags.contains(.displayForumAsTabs)), "canManageTopics": .bool(channel.hasPermission(.manageTopics))]
        } ?? .null
        return ["ready": true, "channel": facts, "legacy": .bool(group != nil), "migrationId": group?.migrationReference.map { .peerKey($0.peerId) } ?? .null]
    }
}
