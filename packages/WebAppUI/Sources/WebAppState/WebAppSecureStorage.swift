import Foundation
import MiniAppSecurity
import TelegramContext
import PlatformServices
import SwiftSignalKit
import TelegramCore

public final class WebAppSecureStorage {
    public enum Error {
        case quotaExceeded, canRestore, storageNotEmpty, keyInvalid, valueInvalid, unknown
    }

    public struct StorageValue: Codable {
        public let timestamp: Int32
        public let accountName: String
        public let value: String
    }

    public struct ExistingKey: Equatable {
        public let uuid: String
        public let accountName: String
        public let timestamp: Int32
    }

    private static let maxKeyCount = 10
    private static let queue = Queue(name: "org.telegram.WebAppSecureStorage")

    private init() {}

    private static func keyPrefix(uuid: String, botId: EnginePeer.Id) -> String {
        WebAppSecureStorageKey.prefix(uuid: uuid, botId: UInt64(bitPattern: botId.toInt64()))
    }

    private static var secrets: PlatformSecrets { Platform.current.secrets }

    private static func allAccounts() -> [String] {
        (try? secrets.accounts(service: WebAppSecureStorageTransfer.service)) ?? []
    }

    private static func countKeys(uuid: String, botId: EnginePeer.Id) -> Int {
        let prefix = keyPrefix(uuid: uuid, botId: botId)
        return allAccounts().filter { $0.hasPrefix(prefix) }.count
    }

    public static func setValue(context: any AccountContextProtocol, botId: EnginePeer.Id, key: String, value: String?) -> Signal<Never, WebAppSecureStorage.Error> {
        switch WebAppSecureStorageKey.validate(key: key, value: value) {
        case .key: return .fail(.keyInvalid)
        case .value: return .fail(.valueInvalid)
        case nil: break
        }
        return combineLatest(
            context.engine.peers.secureBotStorageUuid(),
            context.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: context.account.peerId))
        )
        |> castError(WebAppSecureStorage.Error.self)
        |> deliverOn(queue)
        |> mapToSignal { uuid, accountPeer in
            WebAppSecureStorageTransfer.lock.lock()
            defer { WebAppSecureStorageTransfer.lock.unlock() }
            let account = keyPrefix(uuid: uuid, botId: botId) + key
            guard let value else {
                do {
                    try secrets.remove(service: WebAppSecureStorageTransfer.service, account: account)
                    return .complete()
                } catch {
                    return .fail(.unknown)
                }
            }
            let storageValue = StorageValue(
                timestamp: Int32(Date().timeIntervalSince1970),
                accountName: accountPeer?._asPeer().displayTitle ?? "",
                value: value
            )
            guard let storageValueData = try? JSONEncoder().encode(storageValue) else { return .fail(.unknown) }
            do {
                if try secrets.replace(storageValueData, service: WebAppSecureStorageTransfer.service, account: account) { return .complete() }
                guard countKeys(uuid: uuid, botId: botId) < maxKeyCount else { return .fail(.quotaExceeded) }
                try secrets.add(storageValueData, service: WebAppSecureStorageTransfer.service, account: account)
                return .complete()
            } catch {
                return .fail(.unknown)
            }
        }
    }

    public static func getValue(context: any AccountContextProtocol, botId: EnginePeer.Id, key: String) -> Signal<String?, WebAppSecureStorage.Error> {
        context.engine.peers.secureBotStorageUuid()
        |> castError(WebAppSecureStorage.Error.self)
        |> deliverOn(queue)
        |> mapToSignal { uuid in
            do {
                guard let data = try secrets.read(service: WebAppSecureStorageTransfer.service, account: keyPrefix(uuid: uuid, botId: botId) + key) else {
                    return findRestorableKeys(context: context, botId: botId, key: key)
                    |> castError(WebAppSecureStorage.Error.self)
                    |> mapToSignal { $0.isEmpty ? .single(nil) : .fail(.canRestore) }
                }
                return .single(try JSONDecoder().decode(StorageValue.self, from: data).value)
            } catch {
                return .fail(.unknown)
            }
        }
    }

    public static func checkRestoreAvailability(context: any AccountContextProtocol, botId: EnginePeer.Id, key: String) -> Signal<[ExistingKey], WebAppSecureStorage.Error> {
        combineLatest(context.engine.peers.secureBotStorageUuid(), activeUuids(context: context))
        |> castError(WebAppSecureStorage.Error.self)
        |> deliverOn(queue)
        |> mapToSignal { uuid, activeUuids in
            do {
                try WebAppSecureStorageTransfer().recover(toPrefix: keyPrefix(uuid: uuid, botId: botId), activeUuids: activeUuids)
            } catch {
                return .fail(.unknown)
            }
            guard countKeys(uuid: uuid, botId: botId) == 0 else { return .fail(.storageNotEmpty) }
            return findRestorableKeys(context: context, botId: botId, key: key) |> castError(WebAppSecureStorage.Error.self)
        }
    }

    private static func findRestorableKeys(context: any AccountContextProtocol, botId: EnginePeer.Id, key: String) -> Signal<[ExistingKey], NoError> {
        let storedKeys = getAllStoredKeys(botId: botId, key: key)
        guard !storedKeys.isEmpty else { return .single([]) }
        return activeUuids(context: context) |> map { active in storedKeys.filter { !active.contains($0.uuid) } }
    }

    private static func activeUuids(context: any AccountContextProtocol) -> Signal<Set<String>, NoError> {
        context.sharedContext.activeAccounts
        |> take(1)
        |> mapToSignal { _, accountContexts, _ in
            combineLatest(accountContexts.map { TelegramEngine(account: $0.1).peers.secureBotStorageUuid() }) |> map(Set.init)
        }
    }

    public static func transferAllValues(context: any AccountContextProtocol, fromUuid: String, botId: EnginePeer.Id) -> Signal<Never, WebAppSecureStorage.Error> {
        guard WebAppSecureStorageKey.isValidUuid(fromUuid) else { return .fail(.unknown) }
        return combineLatest(context.engine.peers.secureBotStorageUuid(), activeUuids(context: context))
        |> castError(WebAppSecureStorage.Error.self)
        |> deliverOn(queue)
        |> mapToSignal { toUuid, activeUuids in
            do {
                try WebAppSecureStorageTransfer().transfer(fromPrefix: keyPrefix(uuid: fromUuid, botId: botId), toPrefix: keyPrefix(uuid: toUuid, botId: botId), activeUuids: activeUuids)
                return .complete()
            } catch {
                return .fail(.unknown)
            }
        }
    }

    private static func getAllStoredKeys(botId: EnginePeer.Id, key: String) -> [ExistingKey] {
        let botBits = UInt64(bitPattern: botId.toInt64())
        return allAccounts().compactMap { account in
            guard let parsed = WebAppSecureStorageKey.parse(account: account, botId: botBits),
                  parsed.key == key,
                  let data = try? secrets.read(service: WebAppSecureStorageTransfer.service, account: account),
                  let value = try? JSONDecoder().decode(StorageValue.self, from: data) else { return nil }
            return ExistingKey(uuid: parsed.uuid, accountName: value.accountName, timestamp: value.timestamp)
        }
    }

    public static func clearStorage(context: any AccountContextProtocol, botId: EnginePeer.Id) -> Signal<Never, WebAppSecureStorage.Error> {
        context.engine.peers.secureBotStorageUuid()
        |> castError(WebAppSecureStorage.Error.self)
        |> deliverOn(queue)
        |> mapToSignal { clearStorage(uuid: $0, botId: botId) }
    }

    public static func clearStorage(uuid: String, botId: EnginePeer.Id) -> Signal<Never, WebAppSecureStorage.Error> {
        WebAppSecureStorageTransfer.lock.lock()
        defer { WebAppSecureStorageTransfer.lock.unlock() }
        do {
            let prefix = keyPrefix(uuid: uuid, botId: botId)
            for account in try secrets.accounts(service: WebAppSecureStorageTransfer.service) where account.hasPrefix(prefix) {
                try secrets.remove(service: WebAppSecureStorageTransfer.service, account: account)
            }
            try secrets.remove(service: WebAppSecureStorageTransfer.journalService, account: prefix)
            return .complete()
        } catch {
            return .fail(.unknown)
        }
    }
}
