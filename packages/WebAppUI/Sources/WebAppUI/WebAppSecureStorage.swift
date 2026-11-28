import Foundation
import TelegramContext
import Security
import SwiftSignalKit
import TelegramCore


public final class WebAppSecureStorage {
    public enum Error {
        case quotaExceeded
        case canRestore
        case storageNotEmpty
        case keyInvalid
        case valueInvalid
        case unknown
    }
    
    public struct StorageValue: Codable {
          public let timestamp: Int32
          public let accountName: String
          public let value: String
    }
    
    static private let maxKeyCount = 10
    static private let queue = Queue(name: "org.telegram.WebAppSecureStorage")
    
    private init() {
    }
    
    static private func keyPrefix(uuid: String, botId: EnginePeer.Id) -> String {
        return WebAppSecureStorageKey.prefix(uuid: uuid, botId: UInt64(bitPattern: botId.toInt64()))
    }
    
    static private func makeQuery(uuid: String, botId: EnginePeer.Id, key: String) -> [String: Any] {
        let identifier = self.keyPrefix(uuid: uuid, botId: botId) + key
        return [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrAccount as String: identifier,
            kSecAttrService as String: "TMASecureStorage"
        ]
    }
    
    static private func countKeys(uuid: String, botId: EnginePeer.Id) -> Int {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: "TMASecureStorage",
            kSecMatchLimit as String: kSecMatchLimitAll,
            kSecReturnAttributes as String: true
        ]
        
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        
        if status == errSecSuccess, let items = result as? [[String: Any]] {
            let relevantPrefix = self.keyPrefix(uuid: uuid, botId: botId)
            let count = items.filter {
                if let account = $0[kSecAttrAccount as String] as? String {
                    return account.hasPrefix(relevantPrefix)
                }
                return false
            }.count
            return count
        }
        
        return 0
    }
    
    public static func setValue(context: any AccountContextProtocol, botId: EnginePeer.Id, key: String, value: String?) -> Signal<Never, WebAppSecureStorage.Error> {
        switch WebAppSecureStorageKey.validate(key: key, value: value) {
        case .key:
            return .fail(.keyInvalid)
        case .value:
            return .fail(.valueInvalid)
        case nil:
            break
        }
        return combineLatest(
            context.engine.peers.secureBotStorageUuid(),
            context.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: context.account.peerId))
        )
        |> castError(WebAppSecureStorage.Error.self)
        |> deliverOn(queue)
        |> mapToSignal { uuid, accountPeer in
            WebAppKeychain.lock.lock()
            defer { WebAppKeychain.lock.unlock() }
            var query = makeQuery(uuid: uuid, botId: botId, key: key)
            guard let value else {
                let status = SecItemDelete(query as CFDictionary)
                if status == errSecSuccess || status == errSecItemNotFound {
                    return .complete()
                } else {
                    return .fail(.unknown)
                }
            }
            
            let storageValue = StorageValue(
                timestamp: Int32(CFAbsoluteTimeGetCurrent() + kCFAbsoluteTimeIntervalSince1970),
                accountName: accountPeer?._asPeer().displayTitle ?? "",
                value: value
            )
            
            guard let storageValueData = try? JSONEncoder().encode(storageValue) else {
                return .fail(.unknown)
            }
            
            query[kSecAttrAccessible as String] = kSecAttrAccessibleWhenPasscodeSetThisDeviceOnly
            
            let status = SecItemCopyMatching(query as CFDictionary, nil)
            if status == errSecSuccess {
                let updateQuery: [String: Any] = [
                    kSecValueData as String: storageValueData
                ]
                let updateStatus = SecItemUpdate(query as CFDictionary, updateQuery as CFDictionary)
                if updateStatus == errSecSuccess {
                    return .complete()
                } else {
                    return .fail(.unknown)
                }
            } else if status == errSecItemNotFound {
                let currentCount = countKeys(uuid: uuid, botId: botId)
                if currentCount >= maxKeyCount {
                    return .fail(.quotaExceeded)
                }
                
                query[kSecValueData as String] = storageValueData
                
                let createStatus = SecItemAdd(query as CFDictionary, nil)
                if createStatus == errSecSuccess {
                    return .complete()
                } else {
                    return .fail(.unknown)
                }
            } else {
                return .fail(.unknown)
            }
        }
    }
    
    public static func getValue(context: any AccountContextProtocol, botId: EnginePeer.Id, key: String) -> Signal<String?, WebAppSecureStorage.Error> {
        return context.engine.peers.secureBotStorageUuid()
        |> castError(WebAppSecureStorage.Error.self)
        |> deliverOn(queue)
        |> mapToSignal { uuid in
            var query = makeQuery(uuid: uuid, botId: botId, key: key)
            query[kSecReturnData as String] = true
            query[kSecMatchLimit as String] = kSecMatchLimitOne
            
            var result: CFTypeRef?
            let status = SecItemCopyMatching(query as CFDictionary, &result)
            
            if status == errSecSuccess, let storageValueData = result as? Data, let storageValue = try? JSONDecoder().decode(StorageValue.self, from: storageValueData) {
                return .single(storageValue.value)
            } else if status == errSecItemNotFound {
                return findRestorableKeys(context: context, botId: botId, key: key)
                |> castError(WebAppSecureStorage.Error.self)
                |> mapToSignal { restorableKeys in
                    if !restorableKeys.isEmpty {
                        return .fail(.canRestore)
                    } else {
                        return .single(nil)
                    }
                }
            } else {
                return .fail(.unknown)
            }
        }
    }
    
    public static func checkRestoreAvailability(context: any AccountContextProtocol, botId: EnginePeer.Id, key: String) -> Signal<[ExistingKey], WebAppSecureStorage.Error> {
        return combineLatest(context.engine.peers.secureBotStorageUuid(), activeUuids(context: context))
        |> castError(WebAppSecureStorage.Error.self)
        |> deliverOn(queue)
        |> mapToSignal { uuid, activeUuids in
            do {
                try WebAppSecureStorageTransfer().recover(toPrefix: keyPrefix(uuid: uuid, botId: botId), activeUuids: activeUuids)
            } catch {
                return .fail(.unknown)
            }
            guard countKeys(uuid: uuid, botId: botId) == 0 else {
                return .fail(.storageNotEmpty)
            }
            return findRestorableKeys(context: context, botId: botId, key: key)
            |> castError(WebAppSecureStorage.Error.self)
        }
    }
    
    private static func findRestorableKeys(context: any AccountContextProtocol, botId: EnginePeer.Id, key: String) -> Signal<[ExistingKey], NoError> {
        let storedKeys = getAllStoredKeys(botId: botId, key: key)
        guard !storedKeys.isEmpty else {
            return .single([])
        }
        return activeUuids(context: context)
        |> map { activeUuids in
            return storedKeys.filter { !activeUuids.contains($0.uuid) }
        }
    }

    private static func activeUuids(context: any AccountContextProtocol) -> Signal<Set<String>, NoError> {
        return context.sharedContext.activeAccounts
        |> take(1)
        |> mapToSignal { _, accountContexts, _ in
            let signals = accountContexts.map { TelegramEngine(account: $0.1).peers.secureBotStorageUuid() }
            return combineLatest(signals)
            |> map { Set($0) }
        }
    }
    
    public static func transferAllValues(context: any AccountContextProtocol, fromUuid: String, botId: EnginePeer.Id) -> Signal<Never, WebAppSecureStorage.Error> {
        guard WebAppSecureStorageKey.isValidUuid(fromUuid) else {
            return .fail(.unknown)
        }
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
    
    public struct ExistingKey: Equatable {
        public let uuid: String
        public let accountName: String
        public let timestamp: Int32
    }
    
    private static func getAllStoredKeys(botId: EnginePeer.Id, key: String) -> [ExistingKey] {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: "TMASecureStorage",
            kSecMatchLimit as String: kSecMatchLimitAll,
            kSecReturnAttributes as String: true
            // Don't request data here!
        ]
        
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        
        var storedKeys: [ExistingKey] = []
        
        if status == errSecSuccess, let items = result as? [[String: Any]] {
            for item in items {
                guard let account = item[kSecAttrAccount as String] as? String,
                      let parsed = WebAppSecureStorageKey.parse(account: account, botId: UInt64(bitPattern: botId.toInt64())),
                      parsed.key == key else {
                    continue
                }
                let dataQuery: [String: Any] = [
                    kSecClass as String: kSecClassGenericPassword,
                    kSecAttrService as String: "TMASecureStorage",
                    kSecAttrAccount as String: account,
                    kSecReturnData as String: true,
                    kSecMatchLimit as String: kSecMatchLimitOne
                ]
                var dataResult: CFTypeRef?
                let dataStatus = SecItemCopyMatching(dataQuery as CFDictionary, &dataResult)
                if dataStatus == errSecSuccess, let valueData = dataResult as? Data, let value = try? JSONDecoder().decode(StorageValue.self, from: valueData) {
                    storedKeys.append(ExistingKey(uuid: parsed.uuid, accountName: value.accountName, timestamp: value.timestamp))
                }
            }
        }
        
        return storedKeys
    }

    public static func clearStorage(context: any AccountContextProtocol, botId: EnginePeer.Id) -> Signal<Never, WebAppSecureStorage.Error> {
        return context.engine.peers.secureBotStorageUuid()
        |> castError(WebAppSecureStorage.Error.self)
        |> deliverOn(queue)
        |> mapToSignal { uuid in
            return clearStorage(uuid: uuid, botId: botId)
        }
    }
    
    public static func clearStorage(uuid: String, botId: EnginePeer.Id) -> Signal<Never, WebAppSecureStorage.Error> {
        WebAppKeychain.lock.lock()
        defer { WebAppKeychain.lock.unlock() }
        do {
            let keychain = WebAppKeychain.live
            let prefix = keyPrefix(uuid: uuid, botId: botId)
            for account in try keychain.accounts(service: WebAppSecureStorageTransfer.service) where account.hasPrefix(prefix) {
                try keychain.remove(service: WebAppSecureStorageTransfer.service, account: account)
            }
            try keychain.remove(service: WebAppSecureStorageTransfer.journalService, account: prefix)
            return .complete()
        } catch {
            return .fail(.unknown)
        }
    }
}
