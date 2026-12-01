import Foundation

public struct SecretRequest: Equatable, Identifiable {
    public let name: String
    public let reason: String
    public let requestedAt: Date

    public var id: String { name }
}

public final class SecretVault {
    public static let minimumRedactedLength = 6
    public static let envPath = "/home/hermes/.harness/secrets.env"
    public static let macOnly: Set<String> = ["TGCLOUD_TOKEN"]

    private let store: SecretStore
    private let condition = NSCondition()
    private var pending: [SecretRequest] = []
    private var cache: Cache?
    private(set) var storeReads = 0
    static let cacheLifetime: TimeInterval = 5
    public var onChange: (() -> Void)?
    public var onValuesChange: (() -> Void)?
    public var onRequest: ((SecretRequest) -> Void)?

    public init(store: SecretStore = SecretStore()) {
        self.store = store
    }

    public static func isValidName(_ name: String) -> Bool {
        guard let first = name.unicodeScalars.first, (1 ... 64).contains(name.count), CharacterSet.uppercaseLetters.contains(first) || first == "_" else {
            return false
        }
        return name.unicodeScalars.allSatisfy { ("A" ... "Z").contains($0) || ("0" ... "9").contains($0) || $0 == "_" }
    }

    private struct Cache {
        let values: [String: String]
        let patterns: [(name: String, needles: [Data])]
        let loaded: Date
    }

    public var values: [String: String] {
        condition.lock()
        defer { condition.unlock() }
        return cachedLocked().values
    }

    private func cachedLocked() -> Cache {
        if let cache, Date().timeIntervalSince(cache.loaded) < SecretVault.cacheLifetime {
            return cache
        }
        storeReads += 1
        return rememberLocked(loadLocked())
    }

    @discardableResult
    private func rememberLocked(_ values: [String: String]) -> Cache {
        let redacted = values.filter { $0.value.count >= SecretVault.minimumRedactedLength }.sorted { $0.value.count > $1.value.count }
        let patterns = redacted.map { name, value -> (name: String, needles: [Data]) in
            var needles = [value]
            for escaped in jsonEscaped(value) where !needles.contains(escaped) {
                needles.append(escaped)
            }
            return (name, needles.map { Data($0.utf8) })
        }
        let fresh = Cache(values: values, patterns: patterns, loaded: Date())
        cache = fresh
        return fresh
    }

    public var names: [String] {
        return values.keys.sorted()
    }

    public var requests: [SecretRequest] {
        condition.lock()
        defer { condition.unlock() }
        return pending
    }

    public func set(_ name: String, value: String) throws {
        guard SecretVault.isValidName(name) else {
            throw HarnessError.invalidArgument("secret names use A-Z, 0-9 and _, like GITHUB_TOKEN")
        }
        condition.lock()
        var values: [String: String]
        do {
            values = try loadForWriteLocked()
        } catch {
            condition.unlock()
            throw error
        }
        values[name] = value
        do {
            try saveLocked(values)
        } catch {
            condition.unlock()
            throw error
        }
        rememberLocked(values)
        pending.removeAll { $0.name == name }
        condition.broadcast()
        condition.unlock()
        onValuesChange?()
        onChange?()
    }

    public func remove(_ name: String) throws {
        condition.lock()
        var values: [String: String]
        do {
            values = try loadForWriteLocked()
        } catch {
            condition.unlock()
            throw error
        }
        values.removeValue(forKey: name)
        do {
            try saveLocked(values)
        } catch {
            condition.unlock()
            throw error
        }
        rememberLocked(values)
        condition.unlock()
        onValuesChange?()
        onChange?()
    }

    public func dismiss(_ name: String) {
        condition.lock()
        pending.removeAll { $0.name == name }
        condition.broadcast()
        condition.unlock()
        onChange?()
    }

    public func request(_ name: String, reason: String, wait timeout: TimeInterval) -> Bool {
        condition.lock()
        if loadLocked()[name] != nil {
            condition.unlock()
            return true
        }
        let request = SecretRequest(name: name, reason: String(reason.prefix(300)), requestedAt: Date())
        let isNew = !pending.contains { $0.name == name }
        if isNew {
            pending.append(request)
        }
        condition.unlock()
        if isNew {
            onRequest?(request)
            onChange?()
        }
        let deadline = Date().addingTimeInterval(timeout)
        condition.lock()
        defer { condition.unlock() }
        while loadLocked()[name] == nil && pending.contains(where: { $0.name == name }) && Date() < deadline {
            _ = condition.wait(until: min(deadline, Date().addingTimeInterval(1)))
        }
        if loadLocked()[name] != nil {
            pending.removeAll { $0.name == name }
        }
        return loadLocked()[name] != nil
    }

    public func envFile() -> String {
        return SecretVault.exported(values)
    }

    public static func exported(_ values: [String: String]) -> String {
        let lines = values.filter { !macOnly.contains($0.key) }.sorted { $0.key < $1.key }.map { name, value in
            "export \(name)='\(value.replacingOccurrences(of: "'", with: "'\\''"))'"
        }
        return lines.joined(separator: "\n") + (lines.isEmpty ? "" : "\n")
    }

    public func redact(_ data: Data) -> Data {
        condition.lock()
        let patterns = cachedLocked().patterns
        condition.unlock()
        let present = patterns.filter { pattern in pattern.needles.contains { SecretVault.contains(data, $0) } }
        guard !present.isEmpty, var text = String(data: data, encoding: .utf8) else {
            return data
        }
        for (name, needles) in present {
            for needle in needles {
                text = text.replacingOccurrences(of: String(decoding: needle, as: UTF8.self), with: "[secret \(name)]")
            }
        }
        return Data(text.utf8)
    }

    static func contains(_ data: Data, _ needle: Data) -> Bool {
        guard !needle.isEmpty, data.count >= needle.count else {
            return false
        }
        return data.withUnsafeBytes { haystack in
            needle.withUnsafeBytes { pattern in
                memmem(haystack.baseAddress, haystack.count, pattern.baseAddress, pattern.count) != nil
            }
        }
    }

    private func jsonEscaped(_ value: String) -> [String] {
        return [JSONSerialization.WritingOptions.withoutEscapingSlashes, []].compactMap { options in
            guard let data = try? JSONSerialization.data(withJSONObject: [value], options: options), let text = String(data: data, encoding: .utf8) else {
                return nil
            }
            return String(text.dropFirst(2).dropLast(2))
        }
    }

    private func loadLocked() -> [String: String] {
        return ((try? store.get(.env)) ?? nil).flatMap { try? JSONDecoder().decode([String: String].self, from: Data($0.utf8)) } ?? [:]
    }

    private func loadForWriteLocked() throws -> [String: String] {
        guard let text = try store.get(.env) else {
            return [:]
        }
        guard let values = try? JSONDecoder().decode([String: String].self, from: Data(text.utf8)) else {
            throw HarnessFailure(CoreL10n.message("vault.unreadable")) //TODOLANG
        }
        return values
    }

    private func saveLocked(_ values: [String: String]) throws {
        let data = try JSONEncoder().encode(values)
        try store.set(.env, value: String(decoding: data, as: UTF8.self))
    }
}
