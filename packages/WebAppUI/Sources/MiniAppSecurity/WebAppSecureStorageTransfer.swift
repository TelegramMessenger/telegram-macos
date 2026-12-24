import Foundation
import PlatformServices

package enum WebAppSecureStorageKey {
    static let maxKeyLength = 1024
    static let maxValueLength = 1024 * 1024

    package enum Invalid: Equatable {
        case key
        case value
    }

    static func botPrefix(botId: UInt64) -> String {
        return "WebBot\(botId)U"
    }

    package static func prefix(uuid: String, botId: UInt64) -> String {
        return botPrefix(botId: botId) + uuid + "Key_"
    }

    package static func isValidUuid(_ uuid: String) -> Bool {
        guard !uuid.isEmpty, uuid.utf8.allSatisfy({ $0 >= 48 && $0 <= 57 }), let value = Int64(uuid) else { return false }
        return String(value) == uuid
    }

    package static func parse(account: String, botId: UInt64) -> (uuid: String, key: String)? {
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

    package static func validate(key: String, value: String?) -> Invalid? {
        guard let value else { return nil }
        if key.utf8.count > maxKeyLength { return .key }
        if value.utf8.count > maxValueLength { return .value }
        return nil
    }
}

package struct WebAppSecureStorageTransfer {
    package static let service = "TMASecureStorage"
    package static let journalService = "TMASecureStorage.transfer.v1"
    package static let lock = NSRecursiveLock()
    let secrets: PlatformSecrets

    package init(secrets: PlatformSecrets = Platform.current.secrets) {
        self.secrets = secrets
    }

    @discardableResult
    package func recover(toPrefix: String, activeUuids: Set<String>) throws -> (source: String, conflicts: Int)? {
        Self.lock.lock()
        defer { Self.lock.unlock() }
        guard let data = try secrets.read(service: Self.journalService, account: toPrefix) else { return nil }
        guard let source = String(data: data, encoding: .utf8), WebAppSecureStorageKey.isTransfer(from: source, to: toPrefix, activeUuids: activeUuids) else {
            try secrets.remove(service: Self.journalService, account: toPrefix)
            return nil
        }
        var conflicts = 0
        for account in try secrets.accounts(service: Self.service).filter({ $0.hasPrefix(source) }).sorted() {
            guard let value = try secrets.read(service: Self.service, account: account) else { continue }
            let destination = toPrefix + account.dropFirst(source.count)
            let current = try secrets.read(service: Self.service, account: destination)
            if current == nil {
                try secrets.add(value, service: Self.service, account: destination)
            } else if current != value {
                conflicts += 1
                continue
            }
            guard try secrets.read(service: Self.service, account: destination) == value,
                  try secrets.read(service: Self.service, account: account) == value else {
                throw PlatformSecretsError.failed
            }
            try secrets.remove(service: Self.service, account: account)
        }
        try secrets.remove(service: Self.journalService, account: toPrefix)
        return (source, conflicts)
    }

    package func transfer(fromPrefix: String, toPrefix: String, activeUuids: Set<String>) throws {
        guard WebAppSecureStorageKey.isTransfer(from: fromPrefix, to: toPrefix, activeUuids: activeUuids) else {
            throw PlatformSecretsError.failed
        }
        Self.lock.lock()
        defer { Self.lock.unlock() }
        if let recovered = try recover(toPrefix: toPrefix, activeUuids: activeUuids), recovered.source == fromPrefix {
            guard recovered.conflicts == 0 else { throw PlatformSecretsError.duplicate }
            return
        }
        let allAccounts = try secrets.accounts(service: Self.service)
        guard !allAccounts.contains(where: { $0.hasPrefix(toPrefix) }) else {
            throw PlatformSecretsError.duplicate
        }
        let accounts = allAccounts.filter { $0.hasPrefix(fromPrefix) }.sorted()
        var records: [(source: String, destination: String, data: Data)] = []
        for account in accounts {
            guard let data = try secrets.read(service: Self.service, account: account) else {
                throw PlatformSecretsError.failed
            }
            records.append((account, toPrefix + account.dropFirst(fromPrefix.count), data))
        }
        try secrets.add(Data(fromPrefix.utf8), service: Self.journalService, account: toPrefix)
        for record in records {
            try secrets.add(record.data, service: Self.service, account: record.destination)
            guard try secrets.read(service: Self.service, account: record.destination) == record.data else {
                throw PlatformSecretsError.failed
            }
        }
        for record in records {
            guard try secrets.read(service: Self.service, account: record.source) == record.data,
                  try secrets.read(service: Self.service, account: record.destination) == record.data else {
                throw PlatformSecretsError.failed
            }
        }
        for record in records {
            try secrets.remove(service: Self.service, account: record.source)
        }
        try secrets.remove(service: Self.journalService, account: toPrefix)
    }
}
