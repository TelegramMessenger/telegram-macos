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

public final class WindowsStatusItem: DesktopStatusItem<WindowsTrayIconDescriptor> {
    public init(
        transport: WindowsTrayTransport,
        id: UInt32,
        title: String,
        icon: PlatformStatusIcon? = nil,
        tooltip: String? = nil,
        menu: [PlatformStatusMenuItem] = []
    ) {
        var nextID: UInt32 = 1, known: [PlatformStatusMenuItem] = [], commands: [WindowsTrayMenuCommand] = []
        super.init(transport: DesktopStatusTransport(describe: { icon, tooltip, menu in
            if menu != known {
                known = menu
                commands = WindowsStatusItem.commands(for: menu, nextID: &nextID)
            }
            return WindowsTrayIconDescriptor(id: id, title: title, iconName: icon?.name, isTemplate: icon?.isTemplate ?? false,
                                             tooltip: WindowsTrayTooltip.sanitize(tooltip), menu: menu, commands: commands)
        }, add: transport.add, modify: transport.modify, remove: { transport.remove(id: id) }), icon: icon, tooltip: tooltip, menu: menu)
        keep(transport.observe { [weak self] event in self?.handle(event) })
        if !hasStarted { register() }
    }

    private func handle(_ event: WindowsTrayEvent) {
        switch event {
        case .activated: activate()
        case .secondaryActivated: activate(secondary: true)
        case let .menuCommand(id):
            if let command = registration?.commands.first(where: { $0.commandID == id }) { onMenuAction?(command.itemID) }
        case let .menuItem(id): choose(id)
        case .taskbarCreated: register(replacing: true)
        case .shellLost: registrationLost()
        }
    }

    private static func commands(for items: [PlatformStatusMenuItem], nextID: inout UInt32) -> [WindowsTrayMenuCommand] {
        var commands: [WindowsTrayMenuCommand] = []
        for item in items where item.isEnabled {
            if !item.isSeparator && !item.id.isEmpty {
                commands.append(WindowsTrayMenuCommand(commandID: nextID, itemID: item.id))
                nextID = nextID == .max ? 1 : nextID + 1
            }
            commands += Self.commands(for: item.children, nextID: &nextID)
        }
        return commands
    }
}
