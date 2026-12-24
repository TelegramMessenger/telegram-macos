import Foundation
import LoomCore
import LoomTelegramAPI
import Postbox
import SwiftSignalKit
import TelegramCore

final class ClientContacts {
    private let account: Account
    private let engine: TelegramEngine
    private let sample: Bool

    init(_ account: Account, engine: TelegramEngine, sample: Bool) {
        (self.account, self.engine, self.sample) = (account, engine, sample)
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
