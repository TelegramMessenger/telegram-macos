import Foundation

public struct DesktopStatusTransport<Descriptor> {
    let describe: (PlatformStatusIcon?, String?, [PlatformStatusMenuItem]) -> Descriptor
    let add: (Descriptor, @escaping (Bool) -> Void) -> Void
    let modify: (Descriptor) -> Void
    let remove: () -> Void

    public init(describe: @escaping (PlatformStatusIcon?, String?, [PlatformStatusMenuItem]) -> Descriptor, add: @escaping (Descriptor, @escaping (Bool) -> Void) -> Void,
                modify: @escaping (Descriptor) -> Void, remove: @escaping () -> Void) {
        self.describe = describe
        self.add = add
        self.modify = modify
        self.remove = remove
    }
}

open class DesktopStatusItem<Descriptor: Equatable>: PlatformStatusItem {
    private let transport: DesktopStatusTransport<Descriptor>
    private let lock = NSLock()
    private var icon: PlatformStatusIcon?
    private var tooltip: String?
    private var menu: [PlatformStatusMenuItem]
    private var attempt: UUID?
    private var registered: Descriptor?
    private var removed = false
    private var started = false
    private var observation: PlatformObservation?

    public var onActivate: (() -> Void)?
    public var onSecondaryActivate: (() -> Void)?
    public var onMenuAction: ((String) -> Void)?

    public init(transport: DesktopStatusTransport<Descriptor>, icon: PlatformStatusIcon?, tooltip: String?, menu: [PlatformStatusMenuItem]) {
        self.transport = transport
        self.icon = icon
        self.tooltip = tooltip
        self.menu = menu
    }

    deinit { remove() }

    public var registration: Descriptor? { lock.withLock { registered } }
    public var isAvailable: Bool { registration != nil }
    public var hasStarted: Bool { lock.withLock { started } }

    public func setIcon(_ icon: PlatformStatusIcon?) { change { self.icon = icon } }
    public func setTooltip(_ tooltip: String?) { change { self.tooltip = tooltip } }
    public func setMenu(_ menu: [PlatformStatusMenuItem]) { change { self.menu = menu } }

    public func keep(_ observation: PlatformObservation) { lock.withLock { self.observation = observation } }

    public func remove() {
        let observation: PlatformObservation?? = lock.withLock {
            guard !removed else { return nil }
            defer { self.observation = nil }
            removed = true
            attempt = nil
            registered = nil
            return .some(self.observation)
        }
        guard let observation else { return }
        observation?.cancel()
        transport.remove()
    }

    public func register(replacing: Bool = false) {
        let id = UUID()
        let descriptor: Descriptor? = lock.withLock {
            guard !removed, replacing || registered == nil else { return nil }
            started = true
            attempt = id
            registered = nil
            return transport.describe(icon, tooltip, menu)
        }
        guard let descriptor else { return }
        if replacing {
            transport.remove()
            guard lock.withLock({ attempt == id }) else { return }
        }
        transport.add(descriptor) { [weak self] accepted in
            self?.change {
                guard self?.attempt == id else { return }
                self?.attempt = nil
                self?.registered = accepted ? descriptor : nil
            }
        }
    }

    public func registrationLost() {
        lock.withLock {
            started = true
            attempt = nil
            registered = nil
        }
    }

    public func activate(secondary: Bool = false) {
        let handler = lock.withLock { registered == nil ? nil : secondary ? onSecondaryActivate : onActivate }
        handler?()
    }

    public func choose(_ id: String) {
        let handler = lock.withLock {
            registered != nil && Self.item(id, in: menu).map { $0.isEnabled && !$0.isSeparator } == true ? onMenuAction : nil
        }
        handler?(id)
    }

    private func change(_ body: () -> Void) {
        let update: Descriptor? = lock.withLock {
            body()
            guard let previous = registered else { return nil }
            let current = transport.describe(icon, tooltip, menu)
            registered = current
            return current == previous ? nil : current
        }
        update.map(transport.modify)
    }

    private static func item(_ id: String, in items: [PlatformStatusMenuItem]) -> PlatformStatusMenuItem? {
        for item in items {
            if item.id == id { return item }
            if item.isEnabled, let nested = Self.item(id, in: item.children) { return nested }
        }
        return nil
    }
}
