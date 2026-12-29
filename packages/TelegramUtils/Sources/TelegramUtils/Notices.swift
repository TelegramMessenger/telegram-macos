import SwiftSignalKit
import TelegramCore

final class ApplicationSpecificBoolNotice: Codable {
    init() {}
    init(from decoder: Decoder) throws {}
    func encode(to encoder: Encoder) throws {}
}

final class ApplicationSpecificCounterNotice: Codable {
    let value: Int32
    init(value: Int32) { self.value = value }
    private enum CodingKeys: String, CodingKey { case value = "v" }
}

final class ApplicationSpecificMessageIdSetNotice: Codable {
    private static let maxSize = 10000
    var values: Set<String>
    init(values: Set<String>) { self.values = values }
    private enum CodingKeys: String, CodingKey { case values = "v" }

    func add(_ messageIds: [EngineMessage.Id]) {
        for id in messageIds {
            values.insert("\(id.peerId.toInt64())_\(id.id)")
        }
        if values.count > Self.maxSize {
            values = Set(values.dropFirst(values.count - Self.maxSize))
        }
    }

    func asMessageIds() -> [EngineMessage.Id] {
        values.compactMap { key in
            let parts = key.split(separator: "_")
            guard parts.count == 2, let peerId = Int64(parts[0]), let id = Int32(parts[1]) else { return nil }
            return EngineMessage.Id(peerId: EnginePeer.Id(peerId), namespace: Namespaces.Message.Cloud, id: id)
        }
    }
}

private func noticeKey(_ value: Int32) -> EngineRawValueBoxKey {
    let key = EngineRawValueBoxKey(length: 4)
    key.setInt32(0, value: value)
    return key
}

private func noticeKey(peerId: EnginePeer.Id, key: Int32) -> EngineRawValueBoxKey {
    let v = EngineRawValueBoxKey(length: 12)
    v.setInt64(0, value: peerId.toInt64())
    v.setInt32(8, value: key)
    return v
}

private enum GlobalNotice: Int32 {
    case playedMessageEffectsSet = 3
    case walletGramTooltip = 90

    var entryKey: EngineNoticeEntryKey {
        EngineNoticeEntryKey(namespace: noticeKey(2), key: noticeKey(rawValue))
    }
}

private func botPaymentLiabilityKey(_ peerId: EnginePeer.Id) -> EngineNoticeEntryKey {
    EngineNoticeEntryKey(namespace: noticeKey(1), key: noticeKey(peerId: peerId, key: 0))
}

public struct ApplicationSpecificNotice {
    private static func writeNotice<T: Encodable>(_ accountManager: AccountManager<TelegramAccountManagerTypes>, key: EngineNoticeEntryKey, build: @escaping (AccountManagerModifier<TelegramAccountManagerTypes>) -> T) -> Signal<Void, NoError> {
        accountManager.transaction { transaction in
            if let entry = EngineCodableEntry(build(transaction)) {
                transaction.setNotice(key, entry)
            }
        }
    }

    public static func getWalletGramTooltip(accountManager: AccountManager<TelegramAccountManagerTypes>) -> Signal<Int32, NoError> {
        accountManager.transaction {
            $0.getNotice(GlobalNotice.walletGramTooltip.entryKey)?.get(ApplicationSpecificCounterNotice.self)?.value ?? 0
        }
    }

    public static func incrementWalletGramTooltip(accountManager: AccountManager<TelegramAccountManagerTypes>) -> Signal<Void, NoError> {
        writeNotice(accountManager, key: GlobalNotice.walletGramTooltip.entryKey) {
            let count = $0.getNotice(GlobalNotice.walletGramTooltip.entryKey)?.get(ApplicationSpecificCounterNotice.self)?.value ?? 0
            return ApplicationSpecificCounterNotice(value: count + 1)
        }
    }

    public static func resetWalletGramTooltip(accountManager: AccountManager<TelegramAccountManagerTypes>) -> Signal<Void, NoError> {
        accountManager.transaction { $0.setNotice(GlobalNotice.walletGramTooltip.entryKey, nil) }
    }

    public static func getBotPaymentLiability(accountManager: AccountManager<TelegramAccountManagerTypes>, peerId: EnginePeer.Id) -> Signal<Bool, NoError> {
        accountManager.transaction {
            $0.getNotice(botPaymentLiabilityKey(peerId))?.get(ApplicationSpecificBoolNotice.self) != nil
        }
    }

    public static func setBotPaymentLiability(accountManager: AccountManager<TelegramAccountManagerTypes>, peerId: EnginePeer.Id) -> Signal<Void, NoError> {
        writeNotice(accountManager, key: botPaymentLiabilityKey(peerId)) { _ in ApplicationSpecificBoolNotice() }
    }

    public static func playedMessageEffects(accountManager: AccountManager<TelegramAccountManagerTypes>) -> Signal<[EngineMessage.Id]?, NoError> {
        accountManager.noticeEntry(key: GlobalNotice.playedMessageEffectsSet.entryKey) |> map {
            $0.value?.get(ApplicationSpecificMessageIdSetNotice.self)?.asMessageIds()
        }
    }

    public static func addPlayedMessageEffects(accountManager: AccountManager<TelegramAccountManagerTypes>, values: [EngineMessage.Id]) -> Signal<Void, NoError> {
        writeNotice(accountManager, key: GlobalNotice.playedMessageEffectsSet.entryKey) {
            let current = $0.getNotice(GlobalNotice.playedMessageEffectsSet.entryKey)?.get(ApplicationSpecificMessageIdSetNotice.self) ?? ApplicationSpecificMessageIdSetNotice(values: [])
            current.add(values)
            return current
        }
    }
}
