import Foundation

public protocol DesktopAssistiveState: Equatable {
    init()
    var screenReaderEnabled: Bool { get }
    var switchControlEnabled: Bool { get }
    func displayOptionsDiffer(from other: Self) -> Bool
}

open class DesktopAccessibility<State: DesktopAssistiveState> {
    private enum Channel { case displayOptions, assistiveTechnology }

    private let read: () -> State
    private let speak: (String) -> Void
    private let deliver: (@escaping () -> Void) -> Void
    private let maxAnnouncementUTF16Units: Int
    private let observers = DesktopObservers<State, Channel>(State())
    private var sourceObservation: PlatformObservation?

    public static var defaultMaxAnnouncementUTF16Units: Int { 1024 }

    public init(
        read: @escaping () -> State,
        observeChanges: (@escaping () -> Void) -> PlatformObservation,
        speak: @escaping (String) -> Void,
        maxAnnouncementUTF16Units: Int,
        deliver: @escaping (@escaping () -> Void) -> Void
    ) {
        self.read = read
        self.speak = speak
        self.maxAnnouncementUTF16Units = max(0, maxAnnouncementUTF16Units)
        self.deliver = deliver
        sourceObservation = observeChanges { [weak self] in self?.refresh() }
        refresh()
    }

    deinit { sourceObservation?.cancel() }

    public var state: State { observers.read { $0 } }
    public var voiceOverEnabled: Bool { state.screenReaderEnabled }
    public var switchControlEnabled: Bool { state.switchControlEnabled }

    public func readingOrder(_ children: [Any], header: (items: [Any], frame: CGRect)?) -> [Any] { (header?.items ?? []) + children }
    public func audit(_ root: AnyObject) -> [String] { [] }

    public func announce(_ text: String) {
        guard voiceOverEnabled else { return }
        let sanitized = Self.sanitizeAnnouncement(text, maxUTF16Units: maxAnnouncementUTF16Units)
        if !sanitized.isEmpty { speak(sanitized) }
    }

    open func observeDisplayOptions(_ handler: @escaping () -> Void) -> PlatformObservation { observers.observe(.displayOptions, handler) }
    public func observeAssistiveTechnology(_ handler: @escaping () -> Void) -> PlatformObservation { observers.observe(.assistiveTechnology, handler) }

    public func refresh() {
        let next = read()
        let ids = observers.change { state -> [Channel] in
            let previous = state
            state = next
            let assistive = next.screenReaderEnabled != previous.screenReaderEnabled || next.switchControlEnabled != previous.switchControlEnabled
            return (next.displayOptionsDiffer(from: previous) ? [.displayOptions] : []) + (assistive ? [.assistiveTechnology] : [])
        }.sorted()
        guard !ids.isEmpty else { return }
        deliver { [weak observers] in observers?.notify(ids) }
    }

    public static func sanitizeAnnouncement(_ text: String, maxUTF16Units: Int = defaultMaxAnnouncementUTF16Units) -> String {
        var used = 0
        return String(text.filter { $0 != "\0" }.trimmingCharacters(in: .whitespacesAndNewlines).prefix {
            used += $0.utf16.count
            return used <= maxUTF16Units
        })
    }
}
