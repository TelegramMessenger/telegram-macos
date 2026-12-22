import Foundation
import PlatformServices

public struct StatusNotifierItemDescriptor: Equatable, Sendable {
    public let id: String
    public let title: String
    public let iconName: String?
    public let tooltip: String
    public let menu: [PlatformStatusMenuItem]

    public init(id: String, title: String, iconName: String?, tooltip: String, menu: [PlatformStatusMenuItem]) {
        self.id = id
        self.title = title
        self.iconName = iconName
        self.tooltip = tooltip
        self.menu = menu
    }
}

public enum StatusNotifierEvent: Equatable, Sendable {
    case activated
    case secondaryActivated
    case menuItem(String)
    case watcherAvailable
    case watcherLost
}

public protocol StatusNotifierBus: AnyObject {
    func register(_ item: StatusNotifierItemDescriptor, reply: @escaping (Bool) -> Void)
    func update(_ item: StatusNotifierItemDescriptor)
    func remove()
    func observe(_ handler: @escaping (StatusNotifierEvent) -> Void) -> PlatformObservation
}

public final class LinuxStatusItem: PlatformStatusItem {
    private let bus: StatusNotifierBus
    private let id: String
    private let title: String
    private let lock = NSLock()
    private var icon: PlatformStatusIcon?
    private var tooltip: String?
    private var menu: [PlatformStatusMenuItem]
    private var available = false
    private var removed = false
    private var registered: StatusNotifierItemDescriptor?
    private var observation: PlatformObservation?

    public var onActivate: (() -> Void)?
    public var onSecondaryActivate: (() -> Void)?
    public var onMenuAction: ((String) -> Void)?

    public init(bus: StatusNotifierBus, id: String, title: String, icon: PlatformStatusIcon? = nil, tooltip: String? = nil, menu: [PlatformStatusMenuItem] = []) {
        self.bus = bus
        self.id = id
        self.title = title
        self.icon = icon
        self.tooltip = tooltip
        self.menu = menu
        observation = bus.observe { [weak self] event in self?.handle(event) }
        registerCurrent()
    }

    deinit {
        observation?.cancel()
    }

    public var isAvailable: Bool {
        lock.lock()
        defer { lock.unlock() }
        return available
    }

    public func setIcon(_ icon: PlatformStatusIcon?) {
        lock.lock()
        self.icon = icon
        lock.unlock()
        syncDescriptor()
    }

    public func setTooltip(_ tooltip: String?) {
        lock.lock()
        self.tooltip = tooltip
        lock.unlock()
        syncDescriptor()
    }

    public func setMenu(_ menu: [PlatformStatusMenuItem]) {
        lock.lock()
        self.menu = menu
        lock.unlock()
        syncDescriptor()
    }

    public func remove() {
        lock.lock()
        guard !removed else {
            lock.unlock()
            return
        }
        removed = true
        available = false
        registered = nil
        let observation = self.observation
        self.observation = nil
        lock.unlock()
        observation?.cancel()
        bus.remove()
    }

    private func descriptor() -> StatusNotifierItemDescriptor {
        StatusNotifierItemDescriptor(id: id, title: title, iconName: icon?.name, tooltip: tooltip ?? "", menu: menu)
    }

    private func registerCurrent() {
        lock.lock()
        guard !removed else {
            lock.unlock()
            return
        }
        let descriptor = self.descriptor()
        lock.unlock()
        bus.register(descriptor) { [weak self] accepted in
            self?.registrationReplied(accepted, descriptor: descriptor)
        }
    }

    private func registrationReplied(_ accepted: Bool, descriptor: StatusNotifierItemDescriptor) {
        lock.lock()
        guard !removed else {
            lock.unlock()
            return
        }
        available = accepted
        registered = accepted ? descriptor : nil
        let current = self.descriptor()
        let needsUpdate = accepted && current != descriptor
        lock.unlock()
        if needsUpdate {
            bus.update(current)
            lock.lock()
            registered = current
            lock.unlock()
        }
    }

    private func syncDescriptor() {
        lock.lock()
        guard !removed, available, let previous = registered else {
            lock.unlock()
            return
        }
        let current = descriptor()
        guard current != previous else {
            lock.unlock()
            return
        }
        registered = current
        lock.unlock()
        bus.update(current)
    }

    private func handle(_ event: StatusNotifierEvent) {
        switch event {
        case .activated:
            lock.lock()
            let active = !removed
            lock.unlock()
            if active { onActivate?() }
        case .secondaryActivated:
            lock.lock()
            let active = !removed
            lock.unlock()
            if active { onSecondaryActivate?() }
        case let .menuItem(id):
            lock.lock()
            let item = removed ? nil : findItem(id, in: menu)
            lock.unlock()
            if let item = item, item.isEnabled, !item.isSeparator {
                onMenuAction?(id)
            }
        case .watcherAvailable:
            lock.lock()
            let shouldRegister = !removed && !available
            lock.unlock()
            if shouldRegister { registerCurrent() }
        case .watcherLost:
            lock.lock()
            available = false
            registered = nil
            lock.unlock()
        }
    }

    private func findItem(_ id: String, in items: [PlatformStatusMenuItem]) -> PlatformStatusMenuItem? {
        for item in items {
            if item.id == id { return item }
            if let nested = findItem(id, in: item.children) { return nested }
        }
        return nil
    }
}
