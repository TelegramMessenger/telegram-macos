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

    private let source: DesktopAccessibilitySource
    private let deliver: (@escaping () -> Void) -> Void
    private let maxAnnouncementUTF16Units: Int
    private let observers = PlatformObserverRegistry<(channel: Channel, handler: () -> Void)>()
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

    open var reduceMotion: Bool { lock.withLock { state.reduceMotion } }
    open var reduceTransparency: Bool { lock.withLock { state.reduceTransparency } }
    open var caretBlinkInterval: TimeInterval? { nil }
    public var voiceOverEnabled: Bool { lock.withLock { state.screenReaderEnabled } }
    public var switchControlEnabled: Bool { lock.withLock { state.switchControlEnabled } }

    public func announce(_ text: String) {
        guard voiceOverEnabled else { return }
        let sanitized = DesktopAccessibility.sanitizeAnnouncement(text, maxUTF16Units: maxAnnouncementUTF16Units)
        guard !sanitized.isEmpty else { return }
        source.announce(sanitized)
    }

    open func observeDisplayOptions(_ handler: @escaping () -> Void) -> PlatformObservation {
        observers.register((.displayOptions, handler))
    }

    public func observeAssistiveTechnology(_ handler: @escaping () -> Void) -> PlatformObservation {
        observers.register((.assistiveTechnology, handler))
    }

    public func refresh() {
        let next = source.currentState()
        let ids: [UInt64] = lock.withLock {
            let previous = state
            guard next != previous else { return [] }
            state = next
            let notifyDisplay = next.reduceMotion != previous.reduceMotion || next.reduceTransparency != previous.reduceTransparency
            let notifyAssistive = next.screenReaderEnabled != previous.screenReaderEnabled || next.switchControlEnabled != previous.switchControlEnabled
            return observers.matching { $0.channel == .displayOptions ? notifyDisplay : notifyAssistive }
        }
        guard !ids.isEmpty else { return }
        deliver { [weak self] in self?.observers.deliver(ids) { $0.handler() } }
    }

    package static func truncatedUTF16(_ text: String, maxUnits: Int) -> String {
        guard maxUnits > 0, !text.isEmpty else { return "" }
        var result = "", used = 0
        for character in text where character != "\0" {
            let count = character.utf16.count
            if used + count > maxUnits { break }
            result.append(character)
            used += count
        }
        return result
    }

    public static func sanitizeAnnouncement(_ text: String, maxUTF16Units: Int = defaultMaxAnnouncementUTF16Units) -> String {
        truncatedUTF16(text.filter { $0 != "\0" }.trimmingCharacters(in: .whitespacesAndNewlines), maxUnits: maxUTF16Units)
    }
}
