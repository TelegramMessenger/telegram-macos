import Foundation
import PlatformServices

public struct WindowsSearchItem: Equatable, Sendable {
    public let id: String
    public let title: String
    public let detail: String
    public let kind: String
    public let thumbnailPNG: Data?

    public init(id: String, title: String, detail: String, kind: String, thumbnailPNG: Data? = nil) {
        self.id = id
        self.title = title
        self.detail = detail
        self.kind = kind
        self.thumbnailPNG = thumbnailPNG
    }
}

public enum WindowsSearchActivation: Equatable, Sendable {
    case activateResult(id: String, terms: [String])
    case launchSearch(terms: [String])
}

public protocol WindowsSearchBus: AnyObject {
    func upsert(_ items: [WindowsSearchItem])
    func remove(ids: [String])
    func observe(_ handler: @escaping (WindowsSearchActivation) -> Void) -> PlatformObservation
}

public final class WindowsSearchIndex: PlatformSearchIndex {
    public static let idLimit = 256
    public static let textLimit = 1024
    public static let termLimit = 32

    private enum PendingSync {
        case upsert([WindowsSearchItem])
        case remove([String])
    }

    private let bus: WindowsSearchBus
    private let lock = NSLock()
    private var knownIDs: Set<String> = []
    private var pending: [PendingSync] = []
    private var pendingHead = 0
    private var isDraining = false
    private var handler: ((PlatformSearchRequest) -> Void)?
    private var observation: PlatformObservation?

    public init(bus: WindowsSearchBus) {
        self.bus = bus
        observation = bus.observe { [weak self] in self?.receive($0) }
    }

    deinit {
        observation?.cancel()
    }

    public var onRequest: ((PlatformSearchRequest) -> Void)? {
        get { lock.withLock { handler } }
        set { lock.withLock { handler = newValue } }
    }

    public func update(_ entries: [PlatformSearchEntry]) {
        var thumbnails = PlatformSearchThumbnailCache<Data>()
        var updatedByID: [String: WindowsSearchItem] = [:]
        var order: [String] = []
        for entry in entries {
            guard Self.isValidID(entry.id) else { continue }
            let thumbnail = thumbnails.thumbnail(for: entry.thumbnail) { PlatformPNG.notification($0) }
            let item = WindowsSearchItem(
                id: entry.id,
                title: Self.sanitizeText(entry.title),
                detail: Self.sanitizeText(entry.detail),
                kind: Self.sanitizeText(entry.kind),
                thumbnailPNG: thumbnail
            )
            if updatedByID[entry.id] == nil {
                order.append(entry.id)
            }
            updatedByID[entry.id] = item
        }
        guard !order.isEmpty else { return }
        let items = order.compactMap { updatedByID[$0] }
        let shouldDrain: Bool = lock.withLock {
            for item in items {
                knownIDs.insert(item.id)
            }
            pending.append(.upsert(items))
            guard !isDraining else { return false }
            isDraining = true
            return true
        }
        if shouldDrain {
            drain()
        }
    }

    public func remove(ids: [String]) {
        var seen = Set<String>()
        let validIDs = ids.filter { Self.isValidID($0) && seen.insert($0).inserted }
        guard !validIDs.isEmpty else { return }
        let shouldDrain: Bool = lock.withLock {
            for id in validIDs {
                knownIDs.remove(id)
            }
            pending.append(.remove(validIDs))
            guard !isDraining else { return false }
            isDraining = true
            return true
        }
        if shouldDrain {
            drain()
        }
    }

    private func drain() {
        while true {
            let next: PendingSync? = lock.withLock {
                guard pendingHead < pending.count else {
                    pending.removeAll(keepingCapacity: pending.capacity <= 64)
                    pendingHead = 0
                    isDraining = false
                    return nil
                }
                let action = pending[pendingHead]
                pendingHead += 1
                return action
            }
            guard let next else { return }
            switch next {
            case let .upsert(items):
                bus.upsert(items)
            case let .remove(ids):
                bus.remove(ids: ids)
            }
        }
    }

    private func receive(_ activation: WindowsSearchActivation) {
        switch activation {
        case let .activateResult(id, terms):
            let (isKnown, callback): (Bool, ((PlatformSearchRequest) -> Void)?) = lock.withLock {
                (Self.isValidID(id) && knownIDs.contains(id), handler)
            }
            let cleanTerms = Self.sanitizeTerms(terms)
            callback?(isKnown ? .open(id: id, terms: cleanTerms) : .search(terms: cleanTerms))
        case let .launchSearch(terms):
            let callback = lock.withLock { handler }
            callback?(.search(terms: Self.sanitizeTerms(terms)))
        }
    }

    private static func isValidID(_ id: String) -> Bool {
        guard !id.isEmpty, id.utf8.count <= idLimit else { return false }
        return !id.unicodeScalars.contains { $0.value < 32 || $0.value == 127 || (0x80 ... 0x9F).contains($0.value) }
    }

    static func sanitizeText(_ text: String, maxUTF8Bytes: Int = textLimit) -> String {
        guard !text.isEmpty, maxUTF8Bytes > 0 else { return "" }
        var scalars: [Unicode.Scalar] = []
        scalars.reserveCapacity(min(text.unicodeScalars.count, maxUTF8Bytes))
        var pendingSpace = false
        for scalar in text.unicodeScalars {
            if scalar == "\n" || scalar == "\r" || scalar == "\t" {
                if !scalars.isEmpty { pendingSpace = true }
                continue
            }
            if scalar.value < 32 || scalar.value == 127 || (0x80 ... 0x9F).contains(scalar.value) {
                continue
            }
            if pendingSpace {
                if scalar == " " { continue }
                if scalars.last != " " { scalars.append(" ") }
                pendingSpace = false
            }
            scalars.append(scalar)
        }
        let cleaned = String(String.UnicodeScalarView(scalars)).trimmingCharacters(in: .whitespaces)
        var result = ""
        var usedBytes = 0
        for character in cleaned {
            let count = character.utf8.count
            if usedBytes + count > maxUTF8Bytes { break }
            result.append(character)
            usedBytes += count
        }
        return result
    }

    private static func sanitizeTerms(_ terms: [String]) -> [String] {
        var result: [String] = []
        var remainingBytes = textLimit
        for term in terms.prefix(termLimit) {
            let cleaned = sanitizeText(term, maxUTF8Bytes: remainingBytes)
            guard !cleaned.isEmpty else { continue }
            remainingBytes -= cleaned.utf8.count
            result.append(cleaned)
            if remainingBytes == 0 { break }
        }
        return result
    }
}
