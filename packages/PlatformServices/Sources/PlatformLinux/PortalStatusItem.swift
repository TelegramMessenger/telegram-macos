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

public final class LinuxStatusItem: DesktopStatusItem<StatusNotifierItemDescriptor> {
    public init(bus: StatusNotifierBus, id: String, title: String, icon: PlatformStatusIcon? = nil, tooltip: String? = nil, menu: [PlatformStatusMenuItem] = []) {
        super.init(transport: DesktopStatusTransport(describe: { icon, tooltip, menu in
            StatusNotifierItemDescriptor(id: id, title: title, iconName: icon?.name, tooltip: tooltip ?? "", menu: menu)
        }, add: bus.register, modify: bus.update, remove: bus.remove), icon: icon, tooltip: tooltip, menu: menu)
        keep(bus.observe { [weak self] event in self?.handle(event) })
        register()
    }

    private func handle(_ event: StatusNotifierEvent) {
        switch event {
        case .activated: activate()
        case .secondaryActivated: activate(secondary: true)
        case let .menuItem(id): choose(id)
        case .watcherAvailable: register()
        case .watcherLost: registrationLost()
        }
    }
}
