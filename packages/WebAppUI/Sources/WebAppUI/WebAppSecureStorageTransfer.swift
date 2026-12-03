import Foundation
import Security

enum WebAppSecureStorageKey {
    static let maxKeyLength = 1024
    static let maxValueLength = 1024 * 1024

    enum Invalid: Equatable {
        case key
        case value
    }

    static func botPrefix(botId: UInt64) -> String {
        return "WebBot\(botId)U"
    }

    static func prefix(uuid: String, botId: UInt64) -> String {
        return botPrefix(botId: botId) + uuid + "Key_"
    }

    static func isValidUuid(_ uuid: String) -> Bool {
        guard !uuid.isEmpty, uuid.utf8.allSatisfy({ $0 >= 48 && $0 <= 57 }), let value = Int64(uuid) else { return false }
        return String(value) == uuid
    }

    static func parse(account: String, botId: UInt64) -> (uuid: String, key: String)? {
        let botPrefix = botPrefix(botId: botId)
        guard account.hasPrefix(botPrefix) else { return nil }
        let rest = account.dropFirst(botPrefix.count)
        guard let separator = rest.range(of: "Key_") else { return nil }
        let uuid = String(rest[rest.startIndex ..< separator.lowerBound])
        guard isValidUuid(uuid) else { return nil }
        return (uuid, String(rest[separator.upperBound...]))
    }

    static func parse(prefix: String) -> (botId: UInt64, uuid: String)? {
        guard prefix.hasPrefix("WebBot"), prefix.hasSuffix("Key_") else { return nil }
        let body = prefix.dropFirst("WebBot".count).dropLast("Key_".count)
        guard let separator = body.firstIndex(of: "U") else { return nil }
        let bot = String(body[body.startIndex ..< separator])
        let uuid = String(body[body.index(after: separator)...])
        guard !bot.isEmpty, bot.utf8.allSatisfy({ $0 >= 48 && $0 <= 57 }), let botId = UInt64(bot), isValidUuid(uuid), Self.prefix(uuid: uuid, botId: botId) == prefix else { return nil }
        return (botId, uuid)
    }

    static func isTransfer(from source: String, to destination: String, activeUuids: Set<String>) -> Bool {
        guard let source = parse(prefix: source), let destination = parse(prefix: destination) else { return false }
        return source.botId == destination.botId && source.uuid != destination.uuid && !activeUuids.contains(source.uuid)
    }

    static func validate(key: String, value: String?) -> Invalid? {
        guard let value else { return nil }
        if key.utf8.count > maxKeyLength { return .key }
        if value.utf8.count > maxValueLength { return .value }
        return nil
    }
}

struct WebAppSecureStorageTransfer {
    static let service = "TMASecureStorage"
    static let journalService = "TMASecureStorage.transfer.v1"
    let keychain: WebAppKeychain

    init(keychain: WebAppKeychain = .live) {
        self.keychain = keychain
    }

    func pendingSource(toPrefix: String) throws -> String? {
        guard let data = try keychain.read(service: Self.journalService, account: toPrefix) else { return nil }
        guard let source = String(data: data, encoding: .utf8), !source.isEmpty else {
            throw WebAppKeychain.Failure(status: errSecDecode)
        }
        return source
    }

    @discardableResult
    func recover(toPrefix: String, activeUuids: Set<String>) throws -> (source: String, conflicts: Int)? {
        WebAppKeychain.lock.lock()
        defer { WebAppKeychain.lock.unlock() }
        guard let data = try keychain.read(service: Self.journalService, account: toPrefix) else { return nil }
        guard let source = String(data: data, encoding: .utf8), WebAppSecureStorageKey.isTransfer(from: source, to: toPrefix, activeUuids: activeUuids) else {
            try keychain.remove(service: Self.journalService, account: toPrefix)
            return nil
        }
        var conflicts = 0
        for account in try keychain.accounts(service: Self.service).filter({ $0.hasPrefix(source) }).sorted() {
            guard let value = try keychain.read(service: Self.service, account: account) else { continue }
            let destination = toPrefix + account.dropFirst(source.count)
            let current = try keychain.read(service: Self.service, account: destination)
            if current == nil {
                var query = WebAppKeychain.query(service: Self.service, account: destination)
                query[kSecValueData as String] = value
                query[kSecAttrAccessible as String] = kSecAttrAccessibleWhenPasscodeSetThisDeviceOnly
                let status = keychain.add(query)
                guard status == errSecSuccess else { throw WebAppKeychain.Failure(status: status) }
            } else if current != value {
                conflicts += 1
                continue
            }
            guard try keychain.read(service: Self.service, account: destination) == value,
                  try keychain.read(service: Self.service, account: account) == value else {
                throw WebAppKeychain.Failure(status: errSecDecode)
            }
            try keychain.remove(service: Self.service, account: account)
        }
        try keychain.remove(service: Self.journalService, account: toPrefix)
        return (source, conflicts)
    }

    func transfer(fromPrefix: String, toPrefix: String, activeUuids: Set<String>) throws {
        guard WebAppSecureStorageKey.isTransfer(from: fromPrefix, to: toPrefix, activeUuids: activeUuids) else {
            throw WebAppKeychain.Failure(status: errSecParam)
        }
        WebAppKeychain.lock.lock()
        defer { WebAppKeychain.lock.unlock() }
        if let recovered = try recover(toPrefix: toPrefix, activeUuids: activeUuids), recovered.source == fromPrefix {
            guard recovered.conflicts == 0 else { throw WebAppKeychain.Failure(status: errSecDuplicateItem) }
            return
        }
        let allAccounts = try keychain.accounts(service: Self.service)
        guard !allAccounts.contains(where: { $0.hasPrefix(toPrefix) }) else {
            throw WebAppKeychain.Failure(status: errSecDuplicateItem)
        }
        let accounts = allAccounts.filter { $0.hasPrefix(fromPrefix) }.sorted()
        var records: [(source: String, destination: String, data: Data)] = []
        for account in accounts {
            guard let data = try keychain.read(service: Self.service, account: account) else {
                throw WebAppKeychain.Failure(status: errSecItemNotFound)
            }
            records.append((account, toPrefix + account.dropFirst(fromPrefix.count), data))
        }
        var journal = WebAppKeychain.query(service: Self.journalService, account: toPrefix)
        journal[kSecValueData as String] = Data(fromPrefix.utf8)
        journal[kSecAttrAccessible as String] = kSecAttrAccessibleWhenPasscodeSetThisDeviceOnly
        let status = keychain.add(journal)
        guard status == errSecSuccess else { throw WebAppKeychain.Failure(status: status) }
        for record in records {
            var query = WebAppKeychain.query(service: Self.service, account: record.destination)
            query[kSecValueData as String] = record.data
            query[kSecAttrAccessible as String] = kSecAttrAccessibleWhenPasscodeSetThisDeviceOnly
            let status = keychain.add(query)
            guard status == errSecSuccess else { throw WebAppKeychain.Failure(status: status) }
            guard try keychain.read(service: Self.service, account: record.destination) == record.data else {
                throw WebAppKeychain.Failure(status: errSecDecode)
            }
        }
        for record in records {
            guard try keychain.read(service: Self.service, account: record.source) == record.data,
                  try keychain.read(service: Self.service, account: record.destination) == record.data else {
                throw WebAppKeychain.Failure(status: errSecDecode)
            }
        }
        for record in records {
            try keychain.remove(service: Self.service, account: record.source)
        }
        try keychain.remove(service: Self.journalService, account: toPrefix)
    }
}
