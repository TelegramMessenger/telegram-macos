import Foundation
import PlatformServices

public enum WindowsTrayTooltip {
    public static let maxUTF16Units = 127

    public static func sanitize(_ text: String?, maxUTF16Units: Int = maxUTF16Units) -> String {
        guard let text = text, !text.isEmpty, maxUTF16Units > 0 else { return "" }
        var result = ""
        var usedUnits = 0
        for character in text {
            if character == "\0" { continue }
            let count = character.utf16.count
            if usedUnits + count > maxUTF16Units { break }
            result.append(character)
            usedUnits += count
        }
        return result
    }
}

public struct WindowsTrayMenuCommand: Equatable {
    public let commandID: UInt32
    public let itemID: String

    public init(commandID: UInt32, itemID: String) {
        self.commandID = commandID
        self.itemID = itemID
    }
}

public struct WindowsTrayIconDescriptor: Equatable {
    public let id: UInt32
    public let title: String
    public let iconName: String?
    public let isTemplate: Bool
    public let tooltip: String
    public let menu: [PlatformStatusMenuItem]
    public let commands: [WindowsTrayMenuCommand]

    public init(
        id: UInt32,
        title: String,
        iconName: String?,
        isTemplate: Bool,
        tooltip: String,
        menu: [PlatformStatusMenuItem],
        commands: [WindowsTrayMenuCommand]
    ) {
        self.id = id
        self.title = title
        self.iconName = iconName
        self.isTemplate = isTemplate
        self.tooltip = tooltip
        self.menu = menu
        self.commands = commands
    }
}

public enum WindowsTrayEvent: Equatable {
    case activated
    case secondaryActivated
    case menuCommand(UInt32)
    case menuItem(String)
    case taskbarCreated
    case shellLost
}

public protocol WindowsTrayTransport: AnyObject {
    func add(_ item: WindowsTrayIconDescriptor, reply: @escaping (Bool) -> Void)
    func modify(_ item: WindowsTrayIconDescriptor)
    func remove(id: UInt32)
    func observe(_ handler: @escaping (WindowsTrayEvent) -> Void) -> PlatformObservation
}

public final class WindowsStatusItem: PlatformStatusItem {
    private let transport: WindowsTrayTransport
    private let id: UInt32
    private let title: String
    private let lock = NSLock()
    private var icon: PlatformStatusIcon?
    private var tooltip: String?
    private var menu: [PlatformStatusMenuItem]
    private var commands: [WindowsTrayMenuCommand] = []
    private var commandMap: [UInt32: String] = [:]
    private var available = false
    private var removed = false
    private var registrationAttempt: UInt64 = 0
    private var activeAttempt: UInt64?
    private var nextCommandID: UInt32 = 1
    private var registered: WindowsTrayIconDescriptor?
    private var observation: PlatformObservation?

    public var onActivate: (() -> Void)?
    public var onSecondaryActivate: (() -> Void)?
    public var onMenuAction: ((String) -> Void)?

    public init(
        transport: WindowsTrayTransport,
        id: UInt32,
        title: String,
        icon: PlatformStatusIcon? = nil,
        tooltip: String? = nil,
        menu: [PlatformStatusMenuItem] = []
    ) {
        self.transport = transport
        self.id = id
        self.title = title
        self.icon = icon
        self.tooltip = tooltip
        self.menu = menu
        let built = WindowsStatusItem.buildCommands(for: menu, nextID: &nextCommandID)
        self.commands = built.commands
        self.commandMap = built.map
        observation = transport.observe { [weak self] event in self?.handle(event) }
        registerCurrent(initial: true)
    }

    deinit {
        remove()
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
        guard menu != self.menu else {
            lock.unlock()
            return
        }
        let built = WindowsStatusItem.buildCommands(for: menu, nextID: &nextCommandID)
        self.menu = menu
        self.commands = built.commands
        self.commandMap = built.map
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
        activeAttempt = nil
        registrationAttempt &+= 1
        registered = nil
        commandMap = [:]
        commands = []
        let observation = self.observation
        self.observation = nil
        lock.unlock()
        observation?.cancel()
        transport.remove(id: id)
    }

    private func descriptorLocked() -> WindowsTrayIconDescriptor {
        WindowsTrayIconDescriptor(
            id: id,
            title: title,
            iconName: icon?.name,
            isTemplate: icon?.isTemplate ?? false,
            tooltip: WindowsTrayTooltip.sanitize(tooltip),
            menu: menu,
            commands: commands
        )
    }

    private func registerCurrent(initial: Bool, recreate: Bool = false) {
        lock.lock()
        guard !removed, !initial || registrationAttempt == 0, recreate || !available else {
            lock.unlock()
            return
        }
        let needsRemove = available || (recreate && activeAttempt != nil)
        available = false
        registered = nil
        registrationAttempt &+= 1
        let attempt = registrationAttempt
        activeAttempt = attempt
        let descriptor = descriptorLocked()
        lock.unlock()
        if needsRemove {
            transport.remove(id: id)
            lock.lock()
            let stillCurrent = !removed && activeAttempt == attempt
            lock.unlock()
            guard stillCurrent else { return }
        }
        transport.add(descriptor) { [weak self] accepted in
            self?.registrationReplied(accepted, attempt: attempt, descriptor: descriptor)
        }
    }

    private func registrationReplied(_ accepted: Bool, attempt: UInt64, descriptor: WindowsTrayIconDescriptor) {
        lock.lock()
        guard !removed, activeAttempt == attempt else {
            lock.unlock()
            return
        }
        activeAttempt = nil
        available = accepted
        registered = accepted ? descriptor : nil
        let current = descriptorLocked()
        let needsUpdate = accepted && current != descriptor
        if needsUpdate {
            registered = current
        }
        lock.unlock()
        if needsUpdate {
            transport.modify(current)
        }
    }

    private func syncDescriptor() {
        lock.lock()
        guard !removed, available, let previous = registered else {
            lock.unlock()
            return
        }
        let current = descriptorLocked()
        guard current != previous else {
            lock.unlock()
            return
        }
        registered = current
        lock.unlock()
        transport.modify(current)
    }

    private func handle(_ event: WindowsTrayEvent) {
        switch event {
        case .activated:
            let handler: (() -> Void)?
            lock.lock()
            handler = available ? onActivate : nil
            lock.unlock()
            handler?()
        case .secondaryActivated:
            let handler: (() -> Void)?
            lock.lock()
            handler = available ? onSecondaryActivate : nil
            lock.unlock()
            handler?()
        case let .menuCommand(commandID):
            let matched: (String, ((String) -> Void)?)?
            lock.lock()
            if available, let itemID = commandMap[commandID] {
                matched = (itemID, onMenuAction)
            } else {
                matched = nil
            }
            lock.unlock()
            if let matched = matched {
                matched.1?(matched.0)
            }
        case let .menuItem(itemID):
            let handler: ((String) -> Void)?
            lock.lock()
            if available, let item = WindowsStatusItem.findItem(itemID, in: menu), item.isEnabled, !item.isSeparator {
                handler = onMenuAction
            } else {
                handler = nil
            }
            lock.unlock()
            handler?(itemID)
        case .taskbarCreated:
            registerCurrent(initial: false, recreate: true)
        case .shellLost:
            lock.lock()
            available = false
            activeAttempt = nil
            registrationAttempt &+= 1
            registered = nil
            lock.unlock()
        }
    }

    private static func buildCommands(for items: [PlatformStatusMenuItem], nextID: inout UInt32) -> (commands: [WindowsTrayMenuCommand], map: [UInt32: String]) {
        var commands: [WindowsTrayMenuCommand] = []
        var map: [UInt32: String] = [:]

        func visit(_ list: [PlatformStatusMenuItem]) {
            for item in list {
                if item.isEnabled && !item.isSeparator && !item.id.isEmpty {
                    if nextID == 0 { nextID = 1 }
                    let commandID = nextID
                    nextID &+= 1
                    if nextID == 0 { nextID = 1 }
                    commands.append(WindowsTrayMenuCommand(commandID: commandID, itemID: item.id))
                    map[commandID] = item.id
                }
                if item.isEnabled && !item.children.isEmpty {
                    visit(item.children)
                }
            }
        }

        visit(items)
        return (commands, map)
    }

    private static func findItem(_ id: String, in items: [PlatformStatusMenuItem]) -> PlatformStatusMenuItem? {
        for item in items {
            if item.id == id { return item }
            if item.isEnabled, let nested = findItem(id, in: item.children) { return nested }
        }
        return nil
    }
}
