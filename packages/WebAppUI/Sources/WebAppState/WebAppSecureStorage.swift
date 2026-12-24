import Foundation
import MiniAppSecurity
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

    public struct Account {
        let uuid: Signal<String, NoError>
        let activeUuids: Signal<Set<String>, NoError>
        let displayName: Signal<String, NoError>
        let secrets: PlatformSecrets

        public init(uuid: Signal<String, NoError>, activeUuids: Signal<Set<String>, NoError>, displayName: Signal<String, NoError>,
                    secrets: PlatformSecrets = Platform.current.secrets) {
            self.uuid = uuid
            self.activeUuids = activeUuids
            self.displayName = displayName
            self.secrets = secrets
        }
    }

    private static let maxKeyCount = 10
    private static let queue = Queue(name: "org.telegram.WebAppSecureStorage")

    private init() {}

    private static func keyPrefix(uuid: String, botId: EnginePeer.Id) -> String {
        WebAppSecureStorageKey.prefix(uuid: uuid, botId: UInt64(bitPattern: botId.toInt64()))
    }

    private static func allAccounts(_ secrets: PlatformSecrets) -> [String] {
        (try? secrets.accounts(service: WebAppSecureStorageTransfer.service)) ?? []
    }

    private static func countKeys(_ secrets: PlatformSecrets, uuid: String, botId: EnginePeer.Id) -> Int {
        let prefix = keyPrefix(uuid: uuid, botId: botId)
        return allAccounts(secrets).filter { $0.hasPrefix(prefix) }.count
    }

    public static func setValue(account: Account, botId: EnginePeer.Id, key: String, value: String?) -> Signal<Never, WebAppSecureStorage.Error> {
        switch WebAppSecureStorageKey.validate(key: key, value: value) {
        case .key: return .fail(.keyInvalid)
        case .value: return .fail(.valueInvalid)
        case nil: break
        }
        return combineLatest(account.uuid, account.displayName)
        |> castError(WebAppSecureStorage.Error.self)
        |> deliverOn(queue)
        |> mapToSignal { uuid, displayName in
            WebAppSecureStorageTransfer.lock.lock()
            defer { WebAppSecureStorageTransfer.lock.unlock() }
            let name = keyPrefix(uuid: uuid, botId: botId) + key
            guard let value else {
                do {
                    try account.secrets.remove(service: WebAppSecureStorageTransfer.service, account: name)
                    return .complete()
                } catch {
                    return .fail(.unknown)
                }
            }
            let storageValue = StorageValue(
                timestamp: Int32(Date().timeIntervalSince1970),
                accountName: displayName,
                value: value
            )
            guard let storageValueData = try? JSONEncoder().encode(storageValue) else { return .fail(.unknown) }
            do {
                if try account.secrets.replace(storageValueData, service: WebAppSecureStorageTransfer.service, account: name) { return .complete() }
                guard countKeys(account.secrets, uuid: uuid, botId: botId) < maxKeyCount else { return .fail(.quotaExceeded) }
                try account.secrets.add(storageValueData, service: WebAppSecureStorageTransfer.service, account: name)
                return .complete()
            } catch {
                return .fail(.unknown)
            }
        }
    }

    public static func getValue(account: Account, botId: EnginePeer.Id, key: String) -> Signal<String?, WebAppSecureStorage.Error> {
        account.uuid
        |> castError(WebAppSecureStorage.Error.self)
        |> deliverOn(queue)
        |> mapToSignal { uuid in
            do {
                guard let data = try account.secrets.read(service: WebAppSecureStorageTransfer.service, account: keyPrefix(uuid: uuid, botId: botId) + key) else {
                    return findRestorableKeys(account: account, botId: botId, key: key)
                    |> castError(WebAppSecureStorage.Error.self)
                    |> mapToSignal { $0.isEmpty ? .single(nil) : .fail(.canRestore) }
                }
                return .single(try JSONDecoder().decode(StorageValue.self, from: data).value)
            } catch {
                return .fail(.unknown)
            }
        }
    }

    public static func checkRestoreAvailability(account: Account, botId: EnginePeer.Id, key: String) -> Signal<[ExistingKey], WebAppSecureStorage.Error> {
        combineLatest(account.uuid, account.activeUuids)
        |> castError(WebAppSecureStorage.Error.self)
        |> deliverOn(queue)
        |> mapToSignal { uuid, activeUuids in
            do {
                try WebAppSecureStorageTransfer(secrets: account.secrets).recover(toPrefix: keyPrefix(uuid: uuid, botId: botId), activeUuids: activeUuids)
            } catch {
                return .fail(.unknown)
            }
            guard countKeys(account.secrets, uuid: uuid, botId: botId) == 0 else { return .fail(.storageNotEmpty) }
            return findRestorableKeys(account: account, botId: botId, key: key) |> castError(WebAppSecureStorage.Error.self)
        }
    }

    private static func findRestorableKeys(account: Account, botId: EnginePeer.Id, key: String) -> Signal<[ExistingKey], NoError> {
        let storedKeys = getAllStoredKeys(account.secrets, botId: botId, key: key)
        guard !storedKeys.isEmpty else { return .single([]) }
        return account.activeUuids |> map { active in storedKeys.filter { !active.contains($0.uuid) } }
    }

    public static func transferAllValues(account: Account, fromUuid: String, botId: EnginePeer.Id) -> Signal<Never, WebAppSecureStorage.Error> {
        guard WebAppSecureStorageKey.isValidUuid(fromUuid) else { return .fail(.unknown) }
        return combineLatest(account.uuid, account.activeUuids)
        |> castError(WebAppSecureStorage.Error.self)
        |> deliverOn(queue)
        |> mapToSignal { toUuid, activeUuids in
            do {
                try WebAppSecureStorageTransfer(secrets: account.secrets).transfer(fromPrefix: keyPrefix(uuid: fromUuid, botId: botId), toPrefix: keyPrefix(uuid: toUuid, botId: botId), activeUuids: activeUuids)
                return .complete()
            } catch {
                return .fail(.unknown)
            }
        }
    }

    private static func getAllStoredKeys(_ secrets: PlatformSecrets, botId: EnginePeer.Id, key: String) -> [ExistingKey] {
        let botBits = UInt64(bitPattern: botId.toInt64())
        return allAccounts(secrets).compactMap { account in
            guard let parsed = WebAppSecureStorageKey.parse(account: account, botId: botBits),
                  parsed.key == key,
                  let data = try? secrets.read(service: WebAppSecureStorageTransfer.service, account: account),
                  let value = try? JSONDecoder().decode(StorageValue.self, from: data) else { return nil }
            return ExistingKey(uuid: parsed.uuid, accountName: value.accountName, timestamp: value.timestamp)
        }
    }

    public static func clearStorage(account: Account, botId: EnginePeer.Id) -> Signal<Never, WebAppSecureStorage.Error> {
        account.uuid
        |> castError(WebAppSecureStorage.Error.self)
        |> deliverOn(queue)
        |> mapToSignal { clearStorage(uuid: $0, botId: botId, secrets: account.secrets) }
    }

    public static func clearStorage(uuid: String, botId: EnginePeer.Id, secrets: PlatformSecrets = Platform.current.secrets) -> Signal<Never, WebAppSecureStorage.Error> {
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
