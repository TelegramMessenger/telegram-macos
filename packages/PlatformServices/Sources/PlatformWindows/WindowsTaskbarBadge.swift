public protocol WindowsTaskbarBadgeHost: WindowsApplicationHost {
    var taskbarBadge: WindowsTaskbarBadge { get }
}

public extension WindowsTaskbarBadgeHost {
    var badge: String? {
        get { taskbarBadge.label }
        set { taskbarBadge.update(newValue) }
    }

    func taskbarButtonCreated() {
        taskbarBadge.taskbarButtonCreated()
    }
}

public enum WindowsBadgeNotification: Equatable {
    case update(xml: String)
    case clear
}

public struct WindowsTaskbarOverlay: Equatable {
    public let text: String
    public let accessibilityDescription: String
}

public final class WindowsTaskbarBadge {
    public typealias Completion = (Bool) -> Void
    private typealias Send = (Int32, @escaping Completion) -> Void
    private final class Attempt {}

    private let send: Send
    private var active: Attempt?
    private var delivering = false
    private var applied: Int32?
    private var desired: Int32 = 0
    private var buttonGeneration: UInt64 = 0
    public private(set) var label: String?

    public init(badgeUpdater: @escaping (WindowsBadgeNotification, @escaping Completion) -> Void) {
        send = { count, completion in
            badgeUpdater(count == 0 ? .clear : .update(xml: "<badge value=\"\(count)\"/>"), completion)
        }
    }

    public init(describeUnread: @escaping (Int32) -> String,
                setOverlayIcon: @escaping (WindowsTaskbarOverlay?, @escaping Completion) -> Void) {
        send = { count, completion in
            let overlay = count == 0 ? nil : WindowsTaskbarOverlay(
                text: count > 99 ? "99+" : String(count),
                accessibilityDescription: describeUnread(count)
            )
            setOverlayIcon(overlay, completion)
        }
    }

    public func update(_ label: String?) {
        self.label = label
        desired = max(0, label.flatMap(Int32.init) ?? 0)
        flush()
    }

    public func taskbarButtonCreated() {
        buttonGeneration &+= 1
        active = nil
        applied = desired == 0 ? 0 : nil
        flush()
    }

    public func flush() {
        guard !delivering else { return }
        delivering = true
        defer { delivering = false }
        while active == nil && applied != desired {
            let attempt = Attempt()
            let value = desired
            let generation = buttonGeneration
            active = attempt
            send(value) { [weak self] accepted in
                guard let self = self, self.active === attempt else { return }
                self.active = nil
                self.applied = accepted ? value : nil
                if self.desired != value || self.buttonGeneration != generation { self.flush() }
            }
            if desired == value && buttonGeneration == generation { break }
        }
    }
}
