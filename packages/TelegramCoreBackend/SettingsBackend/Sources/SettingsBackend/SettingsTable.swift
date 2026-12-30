import Foundation
import PlatformServices

public final class SettingsTable {
    public typealias Fields = [String: Data]
    private let lock = NSLock()
    private let writer = DispatchQueue(label: "Telegram.settings.writer", qos: .utility)
    private var fields: Fields
    private var decoded: [String: Any] = [:]
    private var changed = Set<String>()
    private var closed = false
    private var persist: ((Fields, Set<String>) -> Void)?

    public init(_ fields: Fields = [:]) { self.fields = fields }

    private func read<T: Codable>(_ key: String, as type: T.Type) -> T? {
        if let cached = decoded[key] as? T { return cached }
        guard let data = fields[key] else { return nil }
        guard let values = try? JSONDecoder().decode([T].self, from: data), values.count == 1 else { return nil }
        let value = values[0]
        decoded[key] = value
        return value
    }

    public func value<T: Codable>(_ key: String, as type: T.Type = T.self) -> T? {
        lock.lock()
        defer { lock.unlock() }
        return read(key, as: type)
    }

    @discardableResult public func update<T: Codable>(_ key: String, _ transform: (T?) -> T?) -> T? {
        lock.lock()
        guard !closed else { lock.unlock(); return nil }
        let previous = read(key, as: T.self)
        let next = transform(previous)
        let bytes = next.flatMap { try? JSONEncoder().encode([$0]) }
        fields[key] = bytes
        decoded[key] = bytes == nil ? nil : next
        if let persist {
            writer.async { persist(bytes.map { [key: $0] } ?? [:], [key]) }
        } else { changed.insert(key) }
        lock.unlock()
        UserDefaults.announceSettingsChange()
        return previous
    }

    public func set<T: Codable>(_ value: T?, for key: String) { update(key) { _ in value } }

    func restore(_ saved: Fields, persist: ((Fields, Set<String>) -> Void)? = nil) {
        lock.lock()
        defer { lock.unlock() }
        guard persist != nil || self.persist == nil else { return }
        let edits = changed, pending = fields.filter { edits.contains($0.key) }
        fields = saved.filter { !edits.contains($0.key) }.merging(pending) { _, new in new }
        decoded.removeAll()
        guard let persist else { return }
        changed.removeAll()
        self.persist = persist
        if !edits.isEmpty { writer.async { persist(pending, edits) } }
    }

    public func flush() { writer.sync {} }

    func close() {
        lock.lock()
        closed = true
        fields.removeAll()
        decoded.removeAll()
        persist = nil
        lock.unlock()
        flush()
    }

    public func removeKeys(where matches: (String) -> Bool) {
        lock.lock()
        let removed = Set(fields.keys.filter(matches))
        for key in removed { fields[key] = nil; decoded[key] = nil }
        if let persist { writer.async { persist([:], removed) } } else { changed.formUnion(removed) }
        lock.unlock()
    }
}
