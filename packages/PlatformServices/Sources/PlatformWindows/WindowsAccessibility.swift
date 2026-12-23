import Foundation
import PlatformServices

public struct WindowsAssistiveState: Equatable {
    public var screenReaderEnabled: Bool
    public var switchControlEnabled: Bool

    public init(screenReaderEnabled: Bool = false, switchControlEnabled: Bool = false) {
        self.screenReaderEnabled = screenReaderEnabled
        self.switchControlEnabled = switchControlEnabled
    }
}

public protocol WindowsAssistiveSource: AnyObject {
    func currentAssistiveState() -> WindowsAssistiveState
    func observeChanges(_ handler: @escaping () -> Void) -> PlatformObservation
    func announce(_ text: String)
}

public final class WindowsAccessibility: PlatformAccessibility {
    public static let defaultMaxAnnouncementUTF16Units = 1024

    private let appearance: WindowsAppearanceCenter
    private let assistive: WindowsAssistiveSource
    private let deliver: (@escaping () -> Void) -> Void
    private let maxAnnouncementUTF16Units: Int
    private let lock = NSLock()
    private var state: WindowsAssistiveState
    private var observers: [UInt64: () -> Void] = [:]
    private var nextObserverID: UInt64 = 1
    private var sourceObservation: PlatformObservation?

    public init(
        appearance: WindowsAppearanceCenter,
        assistive: WindowsAssistiveSource,
        maxAnnouncementUTF16Units: Int = defaultMaxAnnouncementUTF16Units,
        deliver: @escaping (@escaping () -> Void) -> Void = { DispatchQueue.main.async(execute: $0) }
    ) {
        self.appearance = appearance
        self.assistive = assistive
        self.maxAnnouncementUTF16Units = max(0, maxAnnouncementUTF16Units)
        self.deliver = deliver
        self.state = WindowsAssistiveState()
        self.sourceObservation = assistive.observeChanges { [weak self] in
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
        appearance.reduceMotion
    }

    public var reduceTransparency: Bool {
        appearance.reduceTransparency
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
        let sanitized = WindowsAccessibility.sanitizeAnnouncement(text, maxUTF16Units: maxAnnouncementUTF16Units)
        guard !sanitized.isEmpty else { return }
        assistive.announce(sanitized)
    }

    public func observeDisplayOptions(_ handler: @escaping () -> Void) -> PlatformObservation {
        appearance.observeDisplayOptions(handler)
    }

    public func observeAssistiveTechnology(_ handler: @escaping () -> Void) -> PlatformObservation {
        let id: UInt64
        lock.lock()
        id = nextObserverID
        nextObserverID &+= 1
        if nextObserverID == 0 { nextObserverID = 1 }
        observers[id] = handler
        lock.unlock()
        return PlatformBlockObservation { [weak self] in
            self?.removeObserver(id: id)
        }
    }

    public func refresh() {
        let next = assistive.currentAssistiveState()
        let ids: [UInt64]
        lock.lock()
        guard next != state else {
            lock.unlock()
            return
        }
        state = next
        ids = observers.keys.sorted()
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

    private func removeObserver(id: UInt64) {
        let removed = lock.withLock { observers.removeValue(forKey: id) }
        withExtendedLifetime(removed) {}
    }

    private func notify(_ id: UInt64) {
        let handler: (() -> Void)?
        lock.lock()
        handler = observers[id]
        lock.unlock()
        handler?()
    }
}
