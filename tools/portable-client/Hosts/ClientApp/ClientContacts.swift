import Foundation
import LoomCore
import LoomTelegramAPI
import Postbox
import SwiftSignalKit
import TelegramCore

final class ClientContacts {
    private let account: Account
    private let engine: TelegramEngine
    private let labels: ClientLabels
    private let avatars: ClientAvatars
    private let sample: Bool

    init(_ account: Account, engine: TelegramEngine, labels: ClientLabels, avatars: ClientAvatars, sample: Bool) {
        (self.account, self.engine, self.labels, self.avatars, self.sample) = (account, engine, labels, avatars, sample)
    }

    func read(_ fields: LoomReadRequest.Fields) -> Signal<Value, NoError>? {
        guard case let .directory(isShown) = fields else { return nil }
        return isShown ? engine.data.subscribe(TelegramEngine.EngineData.Item.Contacts.List(includePresences: true)) |> deliverOnMainQueue |> map { [self] in directory($0) } : .never()
    }

    private func directory(_ list: EngineContactList) -> Value {
        ["now": .int(Int(Date().timeIntervalSince1970)), "timeDifference": .double(account.network.globalTimeDifference), "items": .list(list.peers.map { contact in
            let peer = contact._asPeer()
            return ["id": .string(String(peer.id.toInt64())), "title": .string(labels.person(peer)), "avatar": .string(avatars.name(peer)), "isSelf": .bool(peer.id == account.peerId), "verified": .bool(peer.isVerified),
                    "premium": .bool(peer.isPremium), "scam": .bool(peer.isScam), "fake": .bool(peer.isFake), "presence": list.presences[peer.id].map(Self.presence) ?? .null]
        })]
    }

    static func presence(_ presence: EnginePeer.Presence) -> Value {
        func seen(_ status: String, _ isHidden: Bool) -> Value { ["status": .string(status), "at": .int(isHidden ? 0 : Int(presence.lastActivity))] }
        switch presence.status {
        case let .present(until): return ["status": "online", "at": .int(Int(until))]
        case let .recently(isHidden): return seen("recently", isHidden)
        case let .lastWeek(isHidden): return seen("lastWeek", isHidden)
        case let .lastMonth(isHidden): return seen("lastMonth", isHidden)
        case .longTimeAgo: return seen("longAgo", false)
        }
    }

    func write(_ fields: LoomWriteRequest.Fields, _ call: LoomCall) -> Bool {
        let found: Signal<PeerId?, NoError>
        switch fields {
        case let .firstVisibleContact(ids):
            found = engine.data.get(TelegramEngine.EngineData.Item.Contacts.List(includePresences: false)) |> map { list in
                let known = Set(list.peers.map(\.id))
                return ids.lazy.compactMap { $0.asString.flatMap(Int64.init).map { PeerId($0) } }.first(where: known.contains)
            }
        case let .importContact(firstName, lastName, phone, note, _):
            found = sample ? ClientSample.importContact(phone, account.postbox) : engine.contacts.importContact(firstName: firstName, lastName: lastName, phoneNumber: phone, noteText: note, noteEntities: [])
        default: return false
        }
        let _ = (found |> take(1) |> deliverOnMainQueue).start(next: { call.reply($0.map { .string(String($0.toInt64())) } ?? .null) })
        return true
    }
}
