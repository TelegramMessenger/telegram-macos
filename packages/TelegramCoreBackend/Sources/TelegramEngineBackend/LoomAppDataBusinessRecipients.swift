import Foundation
import LoomCore
import LoomTelegramAPI
import Postbox
import SwiftSignalKit
import TelegramCore

enum LoomAppDataBusinessRecipients {
    static let categories: [(name: String, flag: TelegramBusinessRecipients.Categories)] = [
        ("existingChats", .existingChats), ("newChats", .newChats), ("contacts", .contacts), ("nonContacts", .nonContacts)]
    static func peerIds(_ value: Value?) -> [PeerId] { (value?.asList ?? []).compactMap(LoomAppDataRecords.peerId) }
    static func idString(_ id: PeerId) -> Value { .peerKey(id) }
    static func names(_ flags: TelegramBusinessRecipients.Categories) -> [Value] { categories.compactMap { flags.contains($0.flag) ? .string($0.name) : nil } }
    static func flags(_ value: Value?) -> TelegramBusinessRecipients.Categories {
        let names = Set((value?.asList ?? []).map(\.text))
        return categories.reduce(into: TelegramBusinessRecipients.Categories()) { flags, entry in if names.contains(entry.name) { flags.insert(entry.flag) } }
    }
    static func ids(_ recipients: TelegramBusinessRecipients) -> Value { .list(names(recipients.categories) + recipients.additionalPeers.sorted().map(idString)) }
    static func recipients(_ ids: Value?, exclude: Bool) -> TelegramBusinessRecipients {
        TelegramBusinessRecipients(categories: flags(ids), additionalPeers: Set(peerIds(ids)), excludePeers: [], exclude: exclude)
    }
    static func timestamp(_ value: Value?) -> Int32? { value?.asInt.flatMap(Int32.init(exactly:)) }
}

extension LoomAppDataAccountBackend {
    func businessRecipients(_ ids: [Value], _ records: LoomAppDataRecords) -> AppDataSignal {
        guard !ids.isEmpty else { return .single(LoomAppDataUpdate(.list([]))) }
        let engine = engine, category = hooks.businessCategory
        let categories = ids.compactMap { id in category(id.text).map { (name: id.text, peer: $0.peer, title: $0.title) } }
        let peerIds = ids.compactMap(LoomAppDataRecords.peerId)
        let peers = engine.data.get(EngineDataMap(peerIds.map { EngineItem.Peer.Peer(id: $0) }))
        let contacts = engine.data.get(EngineItem.Contacts.List(includePresences: false))
        return combineLatest(hooks.visibility, peers, contacts) |> map { visibility, peers, contacts in
            let contactIds = Set(contacts.peers.map(\.id))
            let shown = peerIds.compactMap { id in visibility.isVisible(id) ? peers[id].flatMap { $0 } : nil }
            let rows: [Value] = categories.map { item in
                .record(["id": .string(item.name), "title": .string(item.title), "avatar": .string(records.avatarName(item.peer.id)), "category": true, "isContact": .null,
                         "verified": false, "scam": false, "fake": false, "premium": false, "emojiStatus": false, "verificationIcon": false])
            } + shown.map { peer in
                guard case var .record(fields) = records.peer(peer, presence: nil) else { return .null }
                fields["category"] = false
                fields["isContact"] = .bool(contactIds.contains(peer.id))
                fields["emojiStatus"] = .bool(peer._asPeer().emojiStatus != nil)
                fields["verificationIcon"] = .bool(peer._asPeer().verificationIconFileId != nil)
                return .record(fields)
            }
            return LoomAppDataUpdate(.list(rows), native: categories.map(\.peer) + shown.map { $0._asPeer() })
        }
    }
    func businessBot(_ peer: EnginePeer, _ records: LoomAppDataRecords) -> Value {
        guard case var .record(fields) = records.peer(peer, presence: nil) else { return .null }
        if case let .user(user) = peer { fields["business"] = .bool(user.botInfo?.flags.contains(.isBusiness) ?? true) } else { fields["business"] = true }
        return .record(fields)
    }
    func businessChatbot(_ records: LoomAppDataRecords) -> AppDataSignal {
        let engine = engine
        return engine.data.get(EngineItem.Peer.BusinessConnectedBot(id: engine.account.peerId))
        |> mapToSignal { connected -> Signal<(TelegramAccountConnectedBot?, EnginePeer?), NoError> in
            guard let connected else { return .single((nil, nil)) }
            return engine.data.get(EngineItem.Peer.Peer(id: connected.id)) |> map { (connected, $0) }
        } |> map { [weak self] connected, peer in
            let saved: Value = connected.map { connected in
                let recipients = connected.recipients
                return [ "bot": LoomAppDataBusinessRecipients.idString(connected.id), "exclude": .bool(recipients.exclude),
                    "categories": .list(LoomAppDataBusinessRecipients.names(recipients.categories)),
                    "peers": .list(recipients.additionalPeers.sorted().map(LoomAppDataBusinessRecipients.idString)),
                    "excludePeers": .list(recipients.excludePeers.sorted().map(LoomAppDataBusinessRecipients.idString)),
                    "rightsMask": .integer(connected.rights.rawValue)]
            } ?? .null
            let bot = peer.flatMap { self?.businessBot($0, records) } ?? .null
            return LoomAppDataUpdate(.record(["bot": bot, "connected": saved]), native: peer.map { [$0._asPeer()] } ?? [])
        }
    }
    func searchBots(_ query: String, _ records: LoomAppDataRecords) -> AppDataSignal {
        guard !query.isEmpty else { return .single(.emptyUpdate) }
        return .single(.emptyUpdate) |> then(engine.contacts.searchRemotePeers(query: query) |> map { [weak self] result in
            var seen: Set<PeerId> = []
            let peers = (result.0 + result.1).prefix(5).map(\.peer).filter { peer in
                guard case let .user(user) = peer, user.botInfo != nil else { return false }
                return seen.insert(peer.id).inserted
            }
            return LoomAppDataUpdate(.list(peers.compactMap { self?.businessBot($0, records) }), native: peers.map { $0._asPeer() })
        })
    }
    func businessMessage(_ kind: String, _ records: LoomAppDataRecords) -> AppDataSignal {
        let engine = engine, me = engine.account.peerId, away = kind == "away", names = away ? ["away", "_away"] : ["hello", "_hello"]
        let saved: Signal<(Value, Int32?), NoError> = away
            ? engine.data.get(EngineItem.Peer.BusinessAwayMessage(id: me)) |> map { (Self.businessMessageRecord(away: $0), $0?.shortcutId) }
            : engine.data.get(EngineItem.Peer.BusinessGreetingMessage(id: me)) |> map { (Self.businessMessageRecord(greeting: $0), $0?.shortcutId) }
        let preview = hooks.messagePreview
        return combineLatest(saved |> take(1), engine.accountData.shortcutMessageList(onlyRemote: false), engine.data.subscribe(EngineItem.Peer.Peer(id: me)))
        |> map { saved, shortcuts, myPeer in
            let item = shortcuts.items.first { saved.1 != nil && $0.id == saved.1 } ?? shortcuts.items.first { names.contains($0.shortcut) }
            let shortcut: Value = item.map { item in
                .record(["id": .optionalInt(item.id), "avatar": .string(myPeer.map { records.avatarName($0.id) } ?? ""), "title": myPeer.map { peer -> Value in
                        if case let .record(fields) = records.peer(peer, presence: nil) { return fields["title"] ?? "" }
                        return ""
                    } ?? "", "preview": preview(item.topMessage._asMessage()), "count": .int(item.totalCount)])
            } ?? .null
            return LoomAppDataUpdate(.record(["saved": saved.0, "shortcut": shortcut]), native: myPeer.map { [$0._asPeer()] } ?? [])
        }
    }
    static func businessMessageRecord(away: TelegramBusinessAwayMessage? = nil, greeting: TelegramBusinessGreetingMessage? = nil) -> Value {
        guard let recipients = away?.recipients ?? greeting?.recipients, let shortcutId = away?.shortcutId ?? greeting?.shortcutId else { return .null }
        var record: LoomRecord = ["shortcutId": .int(Int(shortcutId)), "exclude": .bool(recipients.exclude), "ids": LoomAppDataBusinessRecipients.ids(recipients)]
        if let away {
            switch away.schedule {
            case .always: record["schedule"] = "always"
            case .outsideWorkingHours: record["schedule"] = "outside"
            case let .custom(start, end):
                record["schedule"] = "custom"
                record["start"] = .int(Int(start))
                record["end"] = .int(Int(end))
            }
            record["offline"] = .bool(away.sendWhenOffline)
        }
        if let greeting { record["period"] = .int(greeting.inactivityDays) }
        return .record(record)
    }
    func setChatbot(_ value: Value) {
        guard case let .record(fields) = value else {
            _ = engine.accountData.setAccountConnectedBot(bot: nil).startStandalone()
            return
        }
        guard let bot = fields["bot"].flatMap(LoomAppDataRecords.peerId) else { return }
        let recipients = TelegramBusinessRecipients(categories: LoomAppDataBusinessRecipients.flags(fields["categories"]),
            additionalPeers: Set(LoomAppDataBusinessRecipients.peerIds(fields["peers"])),
            excludePeers: Set(LoomAppDataBusinessRecipients.peerIds(fields["excluded"])), exclude: fields["exclude"]?.isTruthy ?? true)
        let rights = TelegramBusinessBotRights(rawValue: Int32(clamping: fields["rights"]?.asInt ?? 0))
        _ = engine.accountData.setAccountConnectedBot(bot: TelegramAccountConnectedBot(id: bot, recipients: recipients, rights: rights)).startStandalone()
    }
    func setBusinessMessage(_ kind: String, _ value: Value) {
        let away = kind == "away"
        guard case let .record(draft) = value else {
            _ = (away ? engine.accountData.updateBusinessAwayMessage(awayMessage: nil) : engine.accountData.updateBusinessGreetingMessage(greetingMessage: nil)).startStandalone()
            return
        }
        guard let shortcutId = LoomAppDataBusinessRecipients.timestamp(draft["shortcutId"]) else { return }
        let exclude = draft["exclude"]?.isTruthy ?? true, recipients = LoomAppDataBusinessRecipients.recipients(draft["ids"], exclude: exclude)
        if away {
            let schedule: TelegramBusinessAwayMessage.Schedule
            switch draft["schedule"]?.text {
            case "always": schedule = .always
            case "outside": schedule = .outsideWorkingHours
            case "custom":
                guard let start = LoomAppDataBusinessRecipients.timestamp(draft["start"]), let end = LoomAppDataBusinessRecipients.timestamp(draft["end"]) else { return }
                schedule = .custom(beginTimestamp: start, endTimestamp: end)
            default: return
            }
            _ = engine.accountData.updateBusinessAwayMessage(awayMessage: .init(shortcutId: shortcutId, recipients: recipients, schedule: schedule, sendWhenOffline: draft["offline"]?.isTruthy == true)).startStandalone()
        } else {
            guard let period = draft["period"]?.asInt else { return }
            _ = engine.accountData.updateBusinessGreetingMessage(greetingMessage: .init(shortcutId: shortcutId, recipients: recipients, inactivityDays: period)).startStandalone()
        }
    }
}
