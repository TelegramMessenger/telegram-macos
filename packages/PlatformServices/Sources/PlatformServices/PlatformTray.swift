import Foundation

public extension PlatformStatusMenuRow {
    static func window(show: String, hide: String, of application: PlatformApplication = Platform.current.application, isShown: @escaping () -> Bool, activate: @escaping () -> Void) -> Self {
        Self(isShown() ? hide : show) { isShown() ? application.hide() : activate() }
    }
}

public final class PlatformTray {
    private let menu: PlatformStatusItemMenu
    private let application: PlatformApplication
    private let title: String
    private let icon: PlatformStatusIcon
    private let center: NotificationCenter
    private var isWanted = false
    private var observers: [NSObjectProtocol] = []

    public init(title: String, icon: PlatformStatusIcon, application: PlatformApplication = Platform.current.application, center: NotificationCenter = .default, _ make: @escaping () -> PlatformStatusMenu?) {
        self.title = title
        self.icon = icon
        self.application = application
        self.center = center
        menu = PlatformStatusItemMenu(slot: PlatformStatusItemSlot(make: application.makeStatusItem), make)
        observe(.didFinishLaunching) { $0.show($0.isWanted) }
        observe(.willTerminate) { $0.show(false) }
        for event in [PlatformApplicationEvent.didHide, .didUnhide, .didChangeOcclusionState] { observe(event) { $0.refresh() } }
    }

    deinit { observers.forEach(center.removeObserver) }

    public func show(_ shown: Bool) {
        isWanted = shown
        guard menu.show(shown && application.isRunning) else { return }
        menu.item?.setIcon(icon)
        menu.item?.onActivate = { [application] in application.activate(ignoringOtherApps: true) }
        refresh()
    }

    public func refresh() {
        refreshTooltip()
        menu.refresh()
    }

    public func refreshTooltip() {
        let badge = application.dockBadgeLabel ?? ""
        menu.item?.setTooltip(badge.isEmpty ? title : "\(title) (\(badge))")
    }

    private func observe(_ event: PlatformApplicationEvent, _ handler: @escaping (PlatformTray) -> Void) {
        observers.append(center.addObserver(forName: application.notification(event), object: nil, queue: nil) { [weak self] _ in
            if let self { handler(self) }
        })
    }
}
