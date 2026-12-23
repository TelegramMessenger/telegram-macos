import Foundation
import PlatformServices

public struct LinuxAccessibilityState: Equatable {
    public var reduceMotion: Bool
    public var reduceTransparency: Bool
    public var screenReaderEnabled: Bool
    public var switchControlEnabled: Bool

    public init(
        reduceMotion: Bool = false,
        reduceTransparency: Bool = false,
        screenReaderEnabled: Bool = false,
        switchControlEnabled: Bool = false
    ) {
        self.reduceMotion = reduceMotion
        self.reduceTransparency = reduceTransparency
        self.screenReaderEnabled = screenReaderEnabled
        self.switchControlEnabled = switchControlEnabled
    }

    func displayOptionsDiffer(from other: LinuxAccessibilityState) -> Bool {
        reduceMotion != other.reduceMotion || reduceTransparency != other.reduceTransparency
    }

    func assistiveTechnologyDiffers(from other: LinuxAccessibilityState) -> Bool {
        screenReaderEnabled != other.screenReaderEnabled || switchControlEnabled != other.switchControlEnabled
    }
}

public protocol LinuxAccessibilitySource: AnyObject {
    func currentState() -> LinuxAccessibilityState
    func observeChanges(_ handler: @escaping () -> Void) -> PlatformObservation
    func announce(_ text: String)
}

public final class LinuxAccessibility: PlatformAccessibility {
    public static let defaultMaxAnnouncementUTF16Units = 1024

    private enum Channel {
        case displayOptions
        case assistiveTechnology
    }

    private struct Observer {
        let channel: Channel
        let handler: () -> Void
    }

    private let source: LinuxAccessibilitySource
    private let deliver: (@escaping () -> Void) -> Void
    private let maxAnnouncementUTF16Units: Int
    private let lock = NSLock()
    private var state: LinuxAccessibilityState
    private var observers: [UInt64: Observer] = [:]
    private var nextID: UInt64 = 1
    private var sourceObservation: PlatformObservation?

    public init(
        source: LinuxAccessibilitySource,
        maxAnnouncementUTF16Units: Int = defaultMaxAnnouncementUTF16Units,
        deliver: @escaping (@escaping () -> Void) -> Void = { DispatchQueue.main.async(execute: $0) }
    ) {
        self.source = source
        self.maxAnnouncementUTF16Units = max(0, maxAnnouncementUTF16Units)
        self.deliver = deliver
        self.state = LinuxAccessibilityState()
        self.sourceObservation = source.observeChanges { [weak self] in
            self?.refresh()
        }
        self.refresh()
    }

    deinit {
        sourceObservation?.cancel()
    }

    public func readingOrder(_ children: [Any], header: (items: [Any], frame: CGRect)?) -> [Any] {
        guard let header = header else { return children }
        return header.items + children
    }

    public func audit(_ root: AnyObject) -> [String] {
        []
    }

    public var reduceMotion: Bool {
        lock.lock()
        defer { lock.unlock() }
        return state.reduceMotion
    }

    public var reduceTransparency: Bool {
        lock.lock()
        defer { lock.unlock() }
        return state.reduceTransparency
    }

    public var voiceOverEnabled: Bool {
        lock.lock()
        defer { lock.unlock() }
        return state.screenReaderEnabled
    }

    public var switchControlEnabled: Bool {
        lock.lock()
        defer { lock.unlock() }
        return state.switchControlEnabled
    }

    public func announce(_ text: String) {
        guard voiceOverEnabled else { return }
        let sanitized = LinuxAccessibility.sanitizeAnnouncement(text, maxUTF16Units: maxAnnouncementUTF16Units)
        guard !sanitized.isEmpty else { return }
        source.announce(sanitized)
    }

    public func observeDisplayOptions(_ handler: @escaping () -> Void) -> PlatformObservation {
        register(channel: .displayOptions, handler: handler)
    }

    public func observeAssistiveTechnology(_ handler: @escaping () -> Void) -> PlatformObservation {
        register(channel: .assistiveTechnology, handler: handler)
    }

    public func refresh() {
        let next = source.currentState()
        let ids: [UInt64]
        lock.lock()
        let previous = state
        guard next != previous else {
            lock.unlock()
            return
        }
        state = next
        let notifyDisplay = next.displayOptionsDiffer(from: previous)
        let notifyAssistive = next.assistiveTechnologyDiffers(from: previous)
        ids = observers.compactMap { id, observer in
            switch observer.channel {
            case .displayOptions where notifyDisplay:
                return id
            case .assistiveTechnology where notifyAssistive:
                return id
            default:
                return nil
            }
        }.sorted()
        lock.unlock()
        guard !ids.isEmpty else { return }
        deliver { [weak self] in
            ids.forEach { self?.notify($0) }
        }
    }

    public static func sanitizeAnnouncement(_ text: String, maxUTF16Units: Int = defaultMaxAnnouncementUTF16Units) -> String {
        guard maxUTF16Units > 0 else { return "" }
        let trimmed = text.filter { $0 != "\0" }.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }
        var result = ""
        var used = 0
        for character in trimmed {
            let count = character.utf16.count
            if used + count > maxUTF16Units { break }
            result.append(character)
            used += count
        }
        return result
    }

    private func register(channel: Channel, handler: @escaping () -> Void) -> PlatformObservation {
        let id: UInt64
        lock.lock()
        id = nextID
        nextID &+= 1
        if nextID == 0 { nextID = 1 }
        observers[id] = Observer(channel: channel, handler: handler)
        lock.unlock()
        return PlatformBlockObservation { [weak self] in
            self?.removeObserver(id: id)
        }
    }

    private func removeObserver(id: UInt64) {
        let removed = lock.withLock { observers.removeValue(forKey: id) }
        withExtendedLifetime(removed) {}
    }

    private func notify(_ id: UInt64) {
        let handler: (() -> Void)?
        lock.lock()
        handler = observers[id]?.handler
        lock.unlock()
        handler?()
    }
}
