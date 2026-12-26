import Foundation

public struct DesktopAccessibilityState: Equatable {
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

    func displayOptionsDiffer(from other: DesktopAccessibilityState) -> Bool {
        reduceMotion != other.reduceMotion || reduceTransparency != other.reduceTransparency
    }

    func assistiveTechnologyDiffers(from other: DesktopAccessibilityState) -> Bool {
        screenReaderEnabled != other.screenReaderEnabled || switchControlEnabled != other.switchControlEnabled
    }
}

public protocol DesktopAccessibilitySource: AnyObject {
    func currentState() -> DesktopAccessibilityState
    func observeChanges(_ handler: @escaping () -> Void) -> PlatformObservation
    func announce(_ text: String)
}

open class DesktopAccessibility: PlatformAccessibility {
    public static let defaultMaxAnnouncementUTF16Units = 1024

    private enum Channel {
        case displayOptions
        case assistiveTechnology
    }

    private struct Observer {
        let channel: Channel
        let handler: () -> Void
    }

    private let source: DesktopAccessibilitySource
    private let deliver: (@escaping () -> Void) -> Void
    private let maxAnnouncementUTF16Units: Int
    private let observers = PlatformObserverRegistry<Observer>()
    private var lock: NSLock { observers.lock }
    private var state: DesktopAccessibilityState
    private var sourceObservation: PlatformObservation?

    public init(
        source: DesktopAccessibilitySource,
        maxAnnouncementUTF16Units: Int = defaultMaxAnnouncementUTF16Units,
        deliver: @escaping (@escaping () -> Void) -> Void = { DispatchQueue.main.async(execute: $0) }
    ) {
        self.source = source
        self.maxAnnouncementUTF16Units = max(0, maxAnnouncementUTF16Units)
        self.deliver = deliver
        self.state = DesktopAccessibilityState()
        self.sourceObservation = source.observeChanges { [weak self] in
            self?.refresh()
        }
        self.refresh()
    }

    deinit {
        sourceObservation?.cancel()
    }

    open var reduceMotion: Bool {
        lock.lock()
        defer { lock.unlock() }
        return state.reduceMotion
    }

    open var reduceTransparency: Bool {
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
        let sanitized = DesktopAccessibility.sanitizeAnnouncement(text, maxUTF16Units: maxAnnouncementUTF16Units)
        guard !sanitized.isEmpty else { return }
        source.announce(sanitized)
    }

    open func observeDisplayOptions(_ handler: @escaping () -> Void) -> PlatformObservation {
        observers.register(Observer(channel: .displayOptions, handler: handler))
    }

    public func observeAssistiveTechnology(_ handler: @escaping () -> Void) -> PlatformObservation {
        observers.register(Observer(channel: .assistiveTechnology, handler: handler))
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
        ids = observers.entries.compactMap { id, observer in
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

    private func notify(_ id: UInt64) { lock.withLock { observers.entries[id]?.handler }?() }
}
