import Cocoa
import CoreText
import IdentifiedEquatable

public struct InstantPageCodeHighlightKey: ValueEquatable, Hashable {
    public let code: String
    public let language: String
    private let fingerprint: Int

    public init(code: String, language: String) {
        self.code = code
        self.language = language.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        var hasher = Hasher()
        hasher.combine(code)
        hasher.combine(self.language)
        self.fingerprint = hasher.finalize()
    }

    public func hash(into hasher: inout Hasher) {
        hasher.combine(self.fingerprint)
    }

    public func isValueEqual(to rhs: Self) -> Bool {
        self.fingerprint == rhs.fingerprint && self.language == rhs.language && self.code == rhs.code
    }
}

public let instantPageCodeHighlightDidUpdate = Notification.Name("TelegramInstantPageCodeHighlightDidUpdate")

public final class InstantPageCodeHighlight {
    private struct Observer {
        weak var owner: AnyObject?
        let order: UInt64
        let completion: (Bool) -> Void
    }

    private static let queue = DispatchQueue(label: "TelegramCodeHighlightPresentation", qos: .userInitiated)
    public let key: InstantPageCodeHighlightKey
    private let string: NSAttributedString
    private let ranges: [NSRange]
    private let lookup: () -> NSAttributedString?
    private let retryDelays: [TimeInterval]
    private let lock = NSLock()
    private var complete: Bool
    private var updating = false
    private var refreshAgain = false
    private var retryIndex = 0
    private var retryGeneration: UInt64 = 0
    private var observerOrder: UInt64 = 0
    private var observers: [ObjectIdentifier: Observer] = [:]
    private var coloredLines: [CTLine]?

    public convenience init(key: InstantPageCodeHighlightKey, string: NSAttributedString, ranges: [NSRange], complete: Bool, lookup: @escaping () -> NSAttributedString?) {
        self.init(key: key, string: string, ranges: ranges, complete: complete, retryDelays: [1, 2, 4, 8], lookup: lookup)
    }

    init(key: InstantPageCodeHighlightKey, string: NSAttributedString, ranges: [NSRange], complete: Bool, retryDelays: [TimeInterval], lookup: @escaping () -> NSAttributedString?) {
        self.key = key
        self.string = string.copy() as! NSAttributedString
        self.ranges = ranges
        self.complete = complete
        self.retryDelays = retryDelays
        self.lookup = lookup
    }

    public var lines: [CTLine]? {
        self.lock.lock()
        defer { self.lock.unlock() }
        return self.coloredLines
    }

    public func refresh(owner: AnyObject, completion: @escaping (Bool) -> Void) {
        self.lock.lock()
        if self.complete {
            self.lock.unlock()
            return
        }
        self.observers = self.observers.filter { $0.value.owner != nil }
        let id = ObjectIdentifier(owner)
        var evicted: Observer?
        if self.observers[id] == nil, self.observers.count >= 128,
           let oldest = self.observers.min(by: { $0.value.order < $1.value.order })?.key {
            evicted = self.observers.removeValue(forKey: oldest)
        }
        self.observerOrder &+= 1
        self.observers[id] = Observer(owner: owner, order: self.observerOrder, completion: completion)
        self.lock.unlock()
        if let evicted {
            DispatchQueue.main.async {
                if evicted.owner != nil {
                    evicted.completion(false)
                }
            }
        }
        self.startRefresh()
    }

    public func removeObserver(owner: AnyObject) {
        self.lock.lock()
        self.observers.removeValue(forKey: ObjectIdentifier(owner))
        if self.observers.isEmpty {
            self.retryGeneration &+= 1
        }
        self.lock.unlock()
    }

    private func startRefresh(generation: UInt64? = nil) {
        self.lock.lock()
        self.observers = self.observers.filter { $0.value.owner != nil }
        guard !self.complete, !self.observers.isEmpty,
              generation == nil || generation == self.retryGeneration else {
            self.lock.unlock()
            return
        }
        if self.updating {
            self.refreshAgain = true
            self.lock.unlock()
            return
        }
        self.retryGeneration &+= 1
        self.updating = true
        self.lock.unlock()
        Self.queue.async { [weak self] in
            guard let self else {
                return
            }
            var lines: [CTLine]?
            if let highlighted = self.lookup(), highlighted.string == self.string.string {
                let colored = self.string.mutableCopy() as! NSMutableAttributedString
                applyHighlightedCode(highlighted, to: colored, offset: 0)
                let typesetter = CTTypesetterCreateWithAttributedString(colored)
                lines = self.ranges.map { CTTypesetterCreateLineWithOffset(typesetter, CFRange(location: $0.location, length: $0.length), 100.0) }
            }
            DispatchQueue.main.async { [weak self] in
                self?.finish(lines: lines)
            }
        }
    }

    private func finish(lines: [CTLine]?) {
        self.lock.lock()
        self.observers = self.observers.filter { $0.value.owner != nil }
        self.coloredLines = lines
        self.complete = lines != nil
        self.updating = false
        let refreshAgain = self.refreshAgain && lines == nil && !self.observers.isEmpty
        self.refreshAgain = false
        var retry: (delay: TimeInterval, generation: UInt64)?
        if lines == nil, !refreshAgain, !self.observers.isEmpty, self.retryIndex < self.retryDelays.count {
            self.retryGeneration &+= 1
            retry = (self.retryDelays[self.retryIndex], self.retryGeneration)
            self.retryIndex += 1
        }
        let callbacks = refreshAgain || retry != nil ? [] : Array(self.observers.values)
        if !callbacks.isEmpty {
            self.observers.removeAll()
        }
        self.lock.unlock()
        for callback in callbacks where callback.owner != nil {
            callback.completion(lines != nil)
        }
        if refreshAgain {
            self.startRefresh()
        } else if let retry {
            DispatchQueue.main.asyncAfter(deadline: .now() + retry.delay) { [weak self] in
                self?.startRefresh(generation: retry.generation)
            }
        }
    }
}
